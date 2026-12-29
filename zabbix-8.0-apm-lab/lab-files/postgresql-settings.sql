-- PostgreSQL settings of the lab. Explained in extras/tuning.md
-- memory: lab sizing for the WSL2 default (~8 GB RAM shared by all containers)
ALTER SYSTEM SET shared_buffers               = '1GB';
ALTER SYSTEM SET effective_cache_size         = '3GB';
ALTER SYSTEM SET work_mem                     = '8MB';
ALTER SYSTEM SET maintenance_work_mem         = '256MB';
ALTER SYSTEM SET autovacuum_work_mem          = '64MB';
ALTER SYSTEM SET wal_buffers                  = '16MB';
-- connections and workers
ALTER SYSTEM SET listen_addresses             = '*';
ALTER SYSTEM SET max_connections              = 200;
ALTER SYSTEM SET max_worker_processes         = 35;
ALTER SYSTEM SET max_parallel_workers         = 16;
ALTER SYSTEM SET max_parallel_workers_per_gather = 2;
ALTER SYSTEM SET max_locks_per_transaction    = 512;
ALTER SYSTEM SET timescaledb.max_background_workers = 16;
ALTER SYSTEM SET timescaledb.telemetry_level  = 'off';
-- WAL / checkpoints (fewer SSD writes)
ALTER SYSTEM SET wal_compression              = 'lz4';
ALTER SYSTEM SET checkpoint_timeout           = '15min';
ALTER SYSTEM SET checkpoint_completion_target = 0.9;
ALTER SYSTEM SET max_wal_size                 = '4GB';
ALTER SYSTEM SET min_wal_size                 = '512MB';
-- autovacuum / vacuum (low CPU)
ALTER SYSTEM SET autovacuum_max_workers       = 1;
ALTER SYSTEM SET autovacuum_naptime           = '60s';
ALTER SYSTEM SET autovacuum_vacuum_scale_factor  = 0.02;
ALTER SYSTEM SET autovacuum_analyze_scale_factor = 0.02;
ALTER SYSTEM SET autovacuum_vacuum_cost_delay = '100ms';
ALTER SYSTEM SET autovacuum_vacuum_cost_limit = 500;
ALTER SYSTEM SET vacuum_cost_delay            = '2ms';
ALTER SYSTEM SET vacuum_cost_limit            = 300;
ALTER SYSTEM SET vacuum_cost_page_miss        = 10;
-- planner / storage
ALTER SYSTEM SET random_page_cost             = 1.1;
ALTER SYSTEM SET effective_io_concurrency     = 256;
ALTER SYSTEM SET jit                          = off;
ALTER SYSTEM SET default_toast_compression    = 'lz4';
-- PostgreSQL telemetry: jsonlog files for otelcol (7-day ring) + auto_explain plans
ALTER SYSTEM SET logging_collector            = on;
ALTER SYSTEM SET log_destination              = 'jsonlog';
ALTER SYSTEM SET log_directory                = '/var/lib/postgresql/data/log';
ALTER SYSTEM SET log_filename                 = 'postgresql-%a.log';
ALTER SYSTEM SET log_truncate_on_rotation     = on;
ALTER SYSTEM SET log_rotation_age             = '1d';
ALTER SYSTEM SET log_rotation_size            = 0;
ALTER SYSTEM SET log_file_mode                = '0640';
ALTER SYSTEM SET log_min_duration_statement   = '500ms';
ALTER SYSTEM SET log_lock_waits               = on;
ALTER SYSTEM SET log_temp_files               = '10MB';
ALTER SYSTEM SET log_autovacuum_min_duration  = '10s';
ALTER SYSTEM SET session_preload_libraries    = 'auto_explain';
ALTER SYSTEM SET auto_explain.log_min_duration = '500ms';
ALTER SYSTEM SET auto_explain.log_format      = 'json';
ALTER SYSTEM SET auto_explain.log_nested_statements = on;
-- Zabbix DB only: no WAL flush per commit (max ~0.6 s data loss on OS crash, no corruption)
ALTER DATABASE "zabbixDB" SET synchronous_commit = off;
