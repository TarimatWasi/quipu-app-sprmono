package com.tarimatwasi.quipu.contract;

import static org.assertj.core.api.Assertions.assertThat;
import static org.awaitility.Awaitility.await;

import com.tarimatwasi.quipu.support.PostgresContainers;
import io.micrometer.core.instrument.MeterRegistry;
import io.micrometer.core.instrument.Timer;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;
import java.util.Map;
import java.util.Set;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.testcontainers.context.ImportTestcontainers;

/** Early security responses must be observed exactly once, without request data in labels. */
@SpringBootTest(
    webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT,
    properties = {
      "app.rate-limit.per-minute=1",
      "app.admin.document-number=",
      "app.admin.email=",
      "app.edge.required=true",
      "app.edge.secrets=metrics-contract-fixture-secret-00000000"
    })
@ImportTestcontainers(PostgresContainers.class)
class HttpMetricsContractTest {
  @Autowired MeterRegistry registry;

  @Value("${local.server.port}")
  int port;

  @Test
  void observesHttpAndEarly401403429OnceWithoutRawPathsOrQueryParameters() throws Exception {
    Map<String, Integer> expected = Map.of("200", 1, "403", 1, "401", 1, "204", 1, "429", 1);
    assertThat(get("/actuator/health", false)).isEqualTo(200);
    assertThat(get("/bff/auth/csrf?note=private-person@example.test", false)).isEqualTo(403);
    assertThat(get("/bff/admin/refunds/private-person@example.test?month=2026-11", true))
        .isEqualTo(401);
    assertThat(get("/bff/auth/csrf", true)).isEqualTo(204);
    assertThat(get("/bff/auth/csrf", true)).isEqualTo(429);
    await()
        .atMost(Duration.ofSeconds(3))
        .untilAsserted(
            () -> {
              for (var entry : expected.entrySet()) {
                long count =
                    registry
                        .find("http.server.requests")
                        .tag("status", entry.getKey())
                        .timers()
                        .stream()
                        .mapToLong(Timer::count)
                        .sum();
                assertThat(count)
                    .as("status %s", entry.getKey())
                    .isEqualTo(entry.getValue().longValue());
              }
            });
    var timers = registry.find("http.server.requests").timers();
    assertThat(timers.stream().mapToLong(Timer::count).sum()).isEqualTo(5);
    assertThat(timers)
        .allSatisfy(
            timer -> {
              assertThat(timer.getId().getTags().toString())
                  .doesNotContain("private-person", "example.test", "note=");
              assertThat(timer.getId().getTag("uri"))
                  .isIn(
                      Set.of(
                          "UNKNOWN", "/actuator/health", "/bff/auth/csrf", "/bff/admin/refunds"));
            });
    assertThat(registry.find("jvm.memory.used").gauge()).isNotNull();
    assertThat(registry.find("hikaricp.connections.active").gauge()).isNotNull();
  }

  private int get(String path, boolean edge) throws Exception {
    var request = HttpRequest.newBuilder(URI.create("http://127.0.0.1:" + port + path));
    if (edge) {
      request.header("X-Quipu-Edge-Secret", "metrics-contract-fixture-secret-00000000");
    }
    try (var client = HttpClient.newHttpClient()) {
      return client.send(request.build(), HttpResponse.BodyHandlers.discarding()).statusCode();
    }
  }
}
