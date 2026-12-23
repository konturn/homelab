<?php
/**
 * Custom configuration overrides.
 * Deployed by Ansible — DO NOT manually edit on the server.
 * Nextcloud autoloads all *.config.php files from the config directory.
 *
 * Nextcloud manages its own config.php (version, instanceid, etc.)
 * This file provides infrastructure settings and Vault-injected secrets.
 */
$CONFIG = array (
  'memcache.local' => '\OC\Memcache\APCu',
  'memcache.locking' => '\OC\Memcache\APCu',
  'filelocking.enabled' => true,
  'apps_paths' => array (
    0 => array ('path' => '/var/www/html/apps', 'url' => '/apps', 'writable' => false),
    1 => array ('path' => '/var/www/html/custom_apps', 'url' => '/custom_apps', 'writable' => true),
  ),
  'upgrade.disable-web' => false,
  'trusted_domains' => array (
    0 => 'nextcloud.nkontur.com',
  ),
  'datadirectory' => '/data',
  'dbtype' => 'mysql',
  'dbname' => 'nextcloud',
  'dbhost' => 'nextcloud_database',
  'dbtableprefix' => 'oc_',
  'mysql.utf8mb4' => true,
  'dbuser' => 'nextcloud',
  'dbpassword' => '{{ vault_nextcloud_db_password }}',
  'overwrite.cli.url' => 'https://nextcloud.nkontur.com',
  'overwriteprotocol' => 'https',
  // Only the external nginx proxies to Nextcloud (external_http.conf).
  'trusted_proxies' => array (
    0 => '{{ nginx_ip }}',
  ),
  'forwarded_for_headers' => array (
    0 => 'HTTP_X_FORWARDED_FOR',
  ),
  'default_phone_region' => 'US',
  'maintenance_window_start' => 4,
);
