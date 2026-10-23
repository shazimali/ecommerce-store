# ============================================
# Stage 1: Composer dependencies (CACHEABLE)
# ============================================
FROM composer:2 AS vendor

WORKDIR /app

ENV COMPOSER_MEMORY_LIMIT=-1

# Copy ONLY composer files first
COPY composer.json composer.lock ./

RUN composer install \
    --no-dev \
    --no-interaction \
    --prefer-dist \
    --optimize-autoloader \
    --no-scripts \
    --ignore-platform-reqs

# Copy rest of PHP source
COPY . .

# ============================================
# Stage 2: Frontend build (CACHEABLE)
# ============================================
FROM node:18-alpine AS frontend

WORKDIR /app

# Copy ONLY frontend dependency files first
COPY package.json package-lock.json ./

RUN npm ci --no-audit --no-fund

# Copy rest of frontend files
COPY . .

RUN npm run build

# ============================================
# Stage 3: Final Laravel production image
# ============================================
# Pinned to a patched release (CVE-2026-109618, CVE-2026-109619)
FROM php:8.2.35-apache

RUN apt-get update && apt-get install -y \
    git curl zip unzip \
    libpng-dev libjpeg-dev libfreetype6-dev libwebp-dev \
    libzip-dev libxml2-dev libicu-dev libonig-dev \
    && docker-php-ext-configure gd --with-freetype --with-jpeg --with-webp \
    && docker-php-ext-install \
    pdo_mysql \
    mbstring \
    bcmath \
    gd \
    zip \
    intl \
    pcntl \
    posix \
    && pecl install redis \
    && docker-php-ext-enable redis \
    && a2enmod rewrite headers ssl expires deflate \
    && rm -rf /var/lib/apt/lists/*

# Set main domain to avoid Apache warnings
RUN echo "ServerName everydayplastic.co" >> /etc/apache2/apache2.conf

# Copy updated Apache virtual host config
COPY docker/apache/000-default.conf /etc/apache2/sites-available/000-default.conf
RUN a2ensite 000-default.conf

# Disable canonical name enforcement for multi-domain support
RUN sed -i '/<\/VirtualHost>/i UseCanonicalName Off' /etc/apache2/sites-available/000-default.conf

# PHP security overrides
COPY docker/php/security.ini /usr/local/etc/php/conf.d/zz-security.ini

WORKDIR /var/www/everyday_shop

# Copy backend + vendor
COPY --from=vendor /app ./

# Copy built frontend assets only
COPY --from=frontend /app/public ./public

COPY docker/startup.sh /usr/local/bin/startup.sh
RUN chmod +x /usr/local/bin/startup.sh

RUN mkdir -p storage bootstrap/cache \
    && chown -R www-data:www-data . \
    && chmod -R 775 storage bootstrap/cache

EXPOSE 80
CMD ["startup.sh"]
