-- Least-privilege application role. Idempotent: safe to run on every deployment.
-- Run with psql variables:  -v app_password=... -v dbname=conduit
--
-- The master user (conduit_admin) owns the schema and runs migrations; the API
-- connects as conduit_app which can only read/write rows - no DDL, no other databases.

SELECT NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'conduit_app') AS needs_create \gset
\if :needs_create
  CREATE ROLE conduit_app LOGIN;
\endif

-- No NOSUPERUSER here: since PostgreSQL 16 only a true superuser may touch that attribute,
-- and the RDS master user is rds_superuser. CREATE ROLE never grants SUPERUSER anyway.
ALTER ROLE conduit_app WITH LOGIN NOCREATEDB NOCREATEROLE CONNECTION LIMIT 200 PASSWORD :'app_password';
ALTER ROLE conduit_app SET statement_timeout = '15s';
ALTER ROLE conduit_app SET lock_timeout = '5s';
ALTER ROLE conduit_app SET idle_in_transaction_session_timeout = '30s';

REVOKE ALL ON DATABASE :"dbname" FROM PUBLIC;
GRANT CONNECT ON DATABASE :"dbname" TO conduit_app;

GRANT USAGE ON SCHEMA public TO conduit_app;
REVOKE CREATE ON SCHEMA public FROM PUBLIC;

-- Objects the migrations will create later...
ALTER DEFAULT PRIVILEGES FOR ROLE conduit_admin IN SCHEMA public
  GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO conduit_app;
ALTER DEFAULT PRIVILEGES FOR ROLE conduit_admin IN SCHEMA public
  GRANT USAGE, SELECT ON SEQUENCES TO conduit_app;

-- ...and the ones that already exist.
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO conduit_app;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO conduit_app;
