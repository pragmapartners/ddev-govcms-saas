<?php

/**
 * @file
 * #ddev-generated
 *
 * Local settings for GovCMS SaaS on DDEV. Included last by scaffold-tooling's
 * settings.php, so everything platform-wide is already applied.
 */

$databases['default']['default'] = [
  'driver' => 'mysql',
  'database' => 'db',
  'username' => 'db',
  'password' => 'db',
  'host' => 'db',
  'port' => 3306,
  'prefix' => '',
  'collation' => 'utf8mb4_general_ci',
];

// Lagoon routes traffic by host; locally accept DDEV's hostnames.
$settings['trusted_host_patterns'] = ['.*'];

$config['system.logging']['error_level'] = 'verbose';

// Per-developer overrides (not managed by the add-on).
if (file_exists(__DIR__ . '/settings.local.project.php')) {
  include __DIR__ . '/settings.local.project.php';
}
