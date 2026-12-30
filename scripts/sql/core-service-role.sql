-- Role of core-service. Run by scripts/bootstrap-infisical.sh as the administrator, in the platform database,
-- with the password in the psql variable "pw". Idempotent.
\set role correcta_core_service

BEGIN;

SELECT format('CREATE ROLE %I LOGIN', :'role') WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = :'role') \gexec
SELECT format('ALTER ROLE %I NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION PASSWORD %L', :'role', :'pw') \gexec
SELECT format('GRANT CONNECT, CREATE, TEMPORARY ON DATABASE %I TO %I', current_database(), :'role') \gexec

-- Module schemas (MODULE_SCHEMAS in core-service). Those that do not exist yet are created by Flyway.
CREATE TEMPORARY TABLE module_schemas ON COMMIT DROP AS
SELECT oid, nspname FROM pg_namespace
WHERE nspname IN ('core', 'identity', 'cohort', 'assessment', 'workspace', 'evaluation');

SELECT format('ALTER SCHEMA %I OWNER TO %I', nspname, :'role') FROM module_schemas \gexec

-- Tables, views and sequences. Sequences owned by a column follow their table.
SELECT format('ALTER %s %I.%I OWNER TO %I',
              CASE c.relkind WHEN 'v' THEN 'VIEW' WHEN 'm' THEN 'MATERIALIZED VIEW' WHEN 'S' THEN 'SEQUENCE' ELSE 'TABLE' END,
              s.nspname, c.relname, :'role')
FROM pg_class c JOIN module_schemas s ON s.oid = c.relnamespace
WHERE c.relkind IN ('r', 'p', 'v', 'm', 'S')
  AND NOT EXISTS (SELECT 1 FROM pg_depend d
                  WHERE d.classid = 'pg_class'::regclass AND d.objid = c.oid AND d.deptype IN ('a', 'i') AND c.relkind = 'S') \gexec

SELECT format('ALTER ROUTINE %s OWNER TO %I', p.oid::regprocedure, :'role')
FROM pg_proc p JOIN module_schemas s ON s.oid = p.pronamespace \gexec

SELECT format('ALTER TYPE %I.%I OWNER TO %I', s.nspname, t.typname, :'role')
FROM pg_type t JOIN module_schemas s ON s.oid = t.typnamespace
WHERE t.typtype IN ('e', 'd') \gexec

-- By default every role can connect to every database. The owner keeps its access.
SELECT format('REVOKE CONNECT, TEMPORARY ON DATABASE %I FROM PUBLIC', datname)
FROM pg_database WHERE datname IN ('infisical', 'transactional_mail_sender') \gexec

COMMIT;
