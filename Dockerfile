FROM composer:2 AS composer
FROM php:8.4-apache

RUN apt-get update \
    && apt-get install -y --no-install-recommends libpq-dev unzip \
    && docker-php-ext-install pdo_pgsql \
    && rm -rf /var/lib/apt/lists/*

COPY --from=composer /usr/bin/composer /usr/local/bin/composer
WORKDIR /var/www/html
COPY composer.json composer.lock ./
RUN COMPOSER_ALLOW_SUPERUSER=1 composer install --no-dev --no-interaction --no-progress --optimize-autoloader

COPY docker/vhost.conf /etc/apache2/sites-available/000-default.conf
COPY docker/php.ini /usr/local/etc/php/conf.d/timecapsule.ini
COPY docker/entrypoint.sh /usr/local/bin/timecapsule-entrypoint
COPY bin/ bin/
COPY database/ database/
COPY public/ public/
COPY src/ src/
COPY views/ views/

RUN chmod 0755 /usr/local/bin/timecapsule-entrypoint

ARG APP_VERSION=dev
ENV APP_VERSION=${APP_VERSION}
LABEL org.opencontainers.image.revision=${APP_VERSION}

EXPOSE 80
ENTRYPOINT ["timecapsule-entrypoint"]
CMD ["apache2-foreground"]
