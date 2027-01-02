package com.tarimatwasi.quipu.db;

import static org.assertj.core.api.Assertions.assertThat;

import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Statement;
import java.util.Map;
import org.flywaydb.core.Flyway;
import org.junit.jupiter.api.Test;
import org.testcontainers.postgresql.PostgreSQLContainer;

/** TAR-387: the roles of the Supabase Data API keep no access to the schema. */
class PublicApiRolesMigrationTest {

  private static final String REACHABLE =
      "SELECT count(*) FROM pg_class c, pg_roles r"
          + " WHERE c.relnamespace = 'public'::regnamespace AND r.rolname IN ('anon', 'authenticated')"
          + " AND CASE WHEN c.relkind IN ('r', 'p')"
          + " THEN has_table_privilege(r.oid, c.oid, 'SELECT, INSERT, UPDATE, DELETE, TRUNCATE')"
          + " WHEN c.relkind = 'S' THEN has_sequence_privilege(r.oid, c.oid, 'USAGE, SELECT, UPDATE')"
          + " ELSE false END";

  @Test
  void theDataApiRolesKeepNoAccessToExistingOrFutureObjects() throws SQLException {
    // A container of its own: roles are cluster-wide and would change what other migration tests
    // see.
    try (PostgreSQLContainer postgres = new PostgreSQLContainer("postgres:18-alpine")) {
      postgres.start();
      try (Connection owner =
          DriverManager.getConnection(
              postgres.getJdbcUrl(), postgres.getUsername(), postgres.getPassword())) {
        // What Supabase does on a new project.
        exec(owner, "CREATE ROLE anon");
        exec(owner, "CREATE ROLE authenticated");
        exec(
            owner,
            "ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated");
        exec(
            owner,
            "ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON SEQUENCES TO anon, authenticated");

        Flyway.configure()
            .dataSource(postgres.getJdbcUrl(), postgres.getUsername(), postgres.getPassword())
            .locations("classpath:db/migration")
            .placeholders(Map.of("app_role", ""))
            .load()
            .migrate();

        assertThat(count(owner, REACHABLE)).isZero();
        exec(owner, "CREATE TABLE later (id bigint)");
        assertThat(count(owner, REACHABLE)).isZero();
      }
    }
  }

  private static void exec(Connection connection, String sql) throws SQLException {
    try (Statement statement = connection.createStatement()) {
      statement.execute(sql);
    }
  }

  private static long count(Connection connection, String sql) throws SQLException {
    try (Statement statement = connection.createStatement();
        ResultSet rows = statement.executeQuery(sql)) {
      rows.next();
      return rows.getLong(1);
    }
  }
}
