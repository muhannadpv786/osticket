cd ~/osticket

cat > Dockerfile <<'EOF'
# ============================================================
# osTicket - Custom Docker Image
# PHP 8.2 + Apache + MySQL 8
# IMAP + APCu + required PHP extensions
# ============================================================

FROM php:8.2-apache-bookworm

ENV DEBIAN_FRONTEND=noninteractive

# ============================================================
# 1. Install system dependencies
# ============================================================

RUN apt-get update && apt-get install -y \
    git \
    curl \
    unzip \
    cron \
    default-mysql-client \
    pkg-config \
    libfreetype6-dev \
    libjpeg62-turbo-dev \
    libpng-dev \
    libwebp-dev \
    libzip-dev \
    libicu-dev \
    libxml2-dev \
    libkrb5-dev \
    libssl-dev \
    libcurl4-openssl-dev \
    libc-client2007e-dev \
    libonig-dev \
    && rm -rf /var/lib/apt/lists/*

# ============================================================
# 2. Configure GD
# ============================================================

RUN docker-php-ext-configure gd \
    --with-freetype \
    --with-jpeg \
    --with-webp

# ============================================================
# 3. Configure IMAP
# ============================================================

RUN docker-php-ext-configure imap \
    --with-kerberos \
    --with-imap-ssl

# ============================================================
# 4. Install PHP extensions
# ============================================================

RUN docker-php-ext-install -j"$(nproc)" \
    mysqli \
    pdo \
    pdo_mysql \
    gd \
    zip \
    intl \
    mbstring \
    xml \
    curl \
    imap \
    opcache

# ============================================================
# 5. Install APCu
# ============================================================

RUN pecl install apcu \
    && docker-php-ext-enable apcu

# ============================================================
# 6. PHP configuration
# ============================================================

RUN cat > /usr/local/etc/php/conf.d/osticket.ini <<'EOF2'
memory_limit=256M

upload_max_filesize=20M
post_max_size=25M

max_execution_time=300
max_input_time=300

max_input_vars=5000

date.timezone=Asia/Kolkata

display_errors=Off
log_errors=On

session.cookie_httponly=1
session.use_strict_mode=1

opcache.enable=1
opcache.memory_consumption=128
opcache.interned_strings_buffer=8
opcache.max_accelerated_files=10000
opcache.revalidate_freq=60
opcache.validate_timestamps=1
EOF2

# ============================================================
# 7. Apache configuration
# ============================================================

RUN a2enmod rewrite \
    headers \
    expires

# Allow .htaccess overrides
RUN sed -i \
    '/<Directory \/var\/www\/>/,/<\/Directory>/ s/AllowOverride None/AllowOverride All/' \
    /etc/apache2/apache2.conf

# ============================================================
# 8. Download osTicket
# ============================================================

WORKDIR /var/www/html

RUN rm -rf /tmp/osticket \
    && git clone --depth 1 \
       https://github.com/osTicket/osTicket.git \
       /tmp/osticket \
    && cp -a /tmp/osticket/. /var/www/html/ \
    && rm -rf /tmp/osticket

# ============================================================
# 9. Validate osTicket installation
# ============================================================

RUN test -f /var/www/html/bootstrap.php \
    && test -d /var/www/html/include \
    && echo "============================================" \
    && echo "osTicket source installed successfully" \
    && echo "============================================"

# ============================================================
# 10. Create osTicket configuration
# ============================================================

RUN if [ -f /var/www/html/include/ost-sampleconfig.php ]; then \
        cp /var/www/html/include/ost-sampleconfig.php \
           /var/www/html/include/ost-config.php; \
    elif [ -f /var/www/html/include/ost-config.php.default ]; then \
        cp /var/www/html/include/ost-config.php.default \
           /var/www/html/include/ost-config.php; \
    else \
        echo "============================================"; \
        echo "ERROR: osTicket configuration template missing"; \
        echo "Files in include directory:"; \
        find /var/www/html/include -maxdepth 2 -type f | sort; \
        echo "============================================"; \
        exit 1; \
    fi

# ============================================================
# 11. Permissions
# ============================================================

RUN chown -R www-data:www-data /var/www/html \
    && chmod 0666 /var/www/html/include/ost-config.php \
    && find /var/www/html -type d -exec chmod 0755 {} \;

# Configuration must remain writable during installation
RUN chmod 0666 /var/www/html/include/ost-config.php

# ============================================================
# 12. osTicket cron
# ============================================================

RUN echo '*/5 * * * * www-data /usr/local/bin/php /var/www/html/api/cron.php >> /var/log/osticket-cron.log 2>&1' \
    > /etc/cron.d/osticket \
    && chmod 0644 /etc/cron.d/osticket \
    && touch /var/log/osticket-cron.log \
    && chown www-data:www-data /var/log/osticket-cron.log

# ============================================================
# 13. Startup script
# ============================================================

RUN cat > /usr/local/bin/start-osticket.sh <<'SCRIPT'
#!/bin/bash

set -e

echo "============================================"
echo "Starting osTicket"
echo "============================================"

# ------------------------------------------------------------
# Make sure configuration exists
# ------------------------------------------------------------

if [ ! -f /var/www/html/include/ost-config.php ]; then

    echo "Creating osTicket configuration..."

    if [ -f /var/www/html/include/ost-sampleconfig.php ]; then

        cp \
          /var/www/html/include/ost-sampleconfig.php \
          /var/www/html/include/ost-config.php

    elif [ -f /var/www/html/include/ost-config.php.default ]; then

        cp \
          /var/www/html/include/ost-config.php.default \
          /var/www/html/include/ost-config.php

    else

        echo "ERROR: Configuration template not found"
        exit 1

    fi

fi

# ------------------------------------------------------------
# Permissions
# ------------------------------------------------------------

chown www-data:www-data \
    /var/www/html/include/ost-config.php

chmod 0666 \
    /var/www/html/include/ost-config.php

# ------------------------------------------------------------
# Start cron
# ------------------------------------------------------------

echo "Starting cron..."

service cron start

# ------------------------------------------------------------
# Start Apache
# ------------------------------------------------------------

echo "Starting Apache..."

exec apache2-foreground
SCRIPT

RUN chmod +x /usr/local/bin/start-osticket.sh

# ============================================================
# 14. Health check
# ============================================================

HEALTHCHECK --interval=30s \
    --timeout=10s \
    --start-period=30s \
    --retries=3 \
    CMD curl -f http://localhost/ || exit 1

# ============================================================
# 15. Port
# ============================================================

EXPOSE 80

# ============================================================
# 16. Start container
# ============================================================

CMD ["/usr/local/bin/start-osticket.sh"]
EOF
