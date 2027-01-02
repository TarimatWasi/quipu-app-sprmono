package com.tarimatwasi.quipu.contract;

import static org.assertj.core.api.Assertions.assertThat;

import com.tarimatwasi.quipu.support.PostgresContainers;
import com.zaxxer.hikari.HikariDataSource;
import java.time.Clock;
import java.time.ZoneId;
import javax.sql.DataSource;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.testcontainers.context.ImportTestcontainers;
import org.springframework.core.env.Environment;

/** BE-SPR-CFG-05, DAT-03, SEC-08, WEB-05 and QP-SPRMONO-TIM-01: effective configuration. */
@SpringBootTest
@ImportTestcontainers(PostgresContainers.class)
class ConfigurationContractTest {

  @Autowired Environment env;
  @Autowired Clock clock;
  @Autowired DataSource dataSource;

  @Test
  void jpa_validates_schema_and_closes_open_in_view() {
    assertThat(env.getProperty("spring.jpa.hibernate.ddl-auto")).isEqualTo("validate");
    assertThat(env.getProperty("spring.jpa.open-in-view")).isEqualTo("false");
  }

  @Test
  void local_is_the_default_profile() {
    // Perfil técnico de Quipu: without SPRING_PROFILES_ACTIVE the app runs as local; prod must be
    // activated explicitly and then fails without its variables (ProfilesContractTest).
    assertThat(env.getProperty("spring.profiles.default")).isEqualTo("local");
  }

  @Test
  void actuator_exposes_only_health() {
    assertThat(env.getProperty("management.endpoints.web.exposure.include")).isEqualTo("health");
  }

  @Test
  void error_responses_hide_internal_details() {
    // Boot 4 moved these from server.error.* (deprecated) to spring.web.error.*.
    for (var key : new String[] {"message", "stacktrace", "binding-errors"}) {
      assertThat(env.getProperty("spring.web.error.include-" + key)).as(key).isEqualTo("never");
    }
    assertThat(env.getProperty("spring.web.error.include-exception")).isEqualTo("false");
  }

  @Test
  void clock_uses_lima_zone() {
    assertThat(clock.getZone()).isEqualTo(ZoneId.of("America/Lima"));
  }

  @Test
  void local_enablesTheApiDocs() {
    assertThat(env.getProperty("springdoc.api-docs.enabled")).isEqualTo("true");
    assertThat(env.getProperty("springdoc.api-docs.path")).isEqualTo("/api-docs");
    assertThat(env.getProperty("springdoc.swagger-ui.path")).isEqualTo("/swagger-ui.html");
  }

  /**
   * TAR-206: the pool is bounded and a request waits 5 s at most for a connection. TAR-277: it
   * keeps no idle connections, and closes an unused one after a minute, so the database can scale
   * to zero.
   */
  @Test
  void the_connection_pool_is_bounded() {
    var pool = (HikariDataSource) dataSource;
    assertThat(pool.getMaximumPoolSize()).isEqualTo(10);
    assertThat(pool.getConnectionTimeout()).isEqualTo(5_000);
    assertThat(pool.getMinimumIdle()).isEqualTo(1);
    assertThat(pool.getIdleTimeout()).isEqualTo(60_000);
  }
}
