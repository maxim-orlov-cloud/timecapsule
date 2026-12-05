#!/bin/sh
set -eu

# Only the local Compose service opts in. In ECS, migration is a separate task.
if [ "${DB_INIT_ON_START:-false}" = true ]; then
    php bin/init-db.php
fi

install -d -o www-data -g www-data storage/uploads storage/sessions
exec "$@"
