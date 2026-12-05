-- One-off database bootstrap for the shared RDS instance (run by the db-bootstrap ECS task, see db_bootstrap.tf).
-- Idempotent: safe to run again after a password change or a partial failure.
-- psql variables (-v) carry the passwords; :'name' quotes them as SQL literals, so no value is ever spliced as SQL.
-- Connected as the RDS master user (rds_superuser, not a real superuser) to database "postgres".
\set ON_ERROR_STOP on

-- 1. Login roles, one per service (+ reconcile's runtime role, which Postgres row-level security applies to).
SELECT format('CREATE ROLE %I LOGIN', r)
  FROM unnest(ARRAY['reconcile', 'reconcile_app', 'eka', 'gateway', 'keycloak', 'opsagent']) AS r
 WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) \gexec

SELECT format('ALTER ROLE %I WITH LOGIN PASSWORD %L', 'reconcile', :'reconcile_owner_pw') \gexec
SELECT format('ALTER ROLE %I WITH LOGIN PASSWORD %L', 'reconcile_app', :'reconcile_app_pw') \gexec
SELECT format('ALTER ROLE %I WITH LOGIN PASSWORD %L', 'eka', :'eka_pw') \gexec
SELECT format('ALTER ROLE %I WITH LOGIN PASSWORD %L', 'gateway', :'gateway_pw') \gexec
SELECT format('ALTER ROLE %I WITH LOGIN PASSWORD %L', 'keycloak', :'keycloak_pw') \gexec
SELECT format('ALTER ROLE %I WITH LOGIN PASSWORD %L', 'opsagent', :'opsagent_pw') \gexec

-- EKA's first Alembic migration creates NOLOGIN roles eka_api / eka_worker and the API does SET LOCAL ROLE eka_api.
-- PG 16+ does not let a CREATEROLE creator SET to the roles it creates unless createrole_self_grant says so.
ALTER ROLE eka CREATEROLE;
ALTER ROLE eka SET createrole_self_grant = 'set, inherit';

-- 2. The master user must be a member of a role to create a database owned by it (PG 16+ rule).
SELECT format('GRANT %I TO %I', r, current_user)
  FROM unnest(ARRAY['reconcile', 'eka', 'gateway', 'keycloak', 'opsagent']) AS r
 WHERE NOT pg_has_role(current_user, r, 'MEMBER') \gexec

-- 3. One database per service, owned by that service's role (owner = full rights on the public schema in PG 15+).
SELECT format('CREATE DATABASE %I OWNER %I', d, d)
  FROM unnest(ARRAY['reconcile', 'eka', 'gateway', 'keycloak', 'opsagent']) AS d
 WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = d) \gexec

-- Only the owning service (and reconcile's runtime role) may connect to each database.
SELECT format('REVOKE CONNECT ON DATABASE %I FROM PUBLIC', d)
  FROM unnest(ARRAY['reconcile', 'eka', 'gateway', 'keycloak', 'opsagent']) AS d \gexec
GRANT CONNECT ON DATABASE reconcile TO reconcile, reconcile_app;
GRANT CONNECT ON DATABASE eka TO eka;
GRANT CONNECT ON DATABASE gateway TO gateway;
GRANT CONNECT ON DATABASE keycloak TO keycloak;
GRANT CONNECT ON DATABASE opsagent TO opsagent;

-- 4. Extensions (pgvector is an extension, not a separate engine). Created here by the master user so the services'
-- own migrations (CREATE EXTENSION IF NOT EXISTS ...) become no-ops and need no extra privilege.
\connect reconcile
CREATE EXTENSION IF NOT EXISTS vector;
CREATE EXTENSION IF NOT EXISTS hstore;
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

\connect eka
CREATE EXTENSION IF NOT EXISTS vector;

\connect gateway
CREATE EXTENSION IF NOT EXISTS vector;

\echo 'db bootstrap: done'
