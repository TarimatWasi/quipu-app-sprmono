package com.tarimatwasi.quipu.shared.infrastructure.config;

import static org.assertj.core.api.Assertions.assertThat;

import com.sun.net.httpserver.HttpServer;
import io.micrometer.core.instrument.Clock;
import io.micrometer.core.instrument.Timer;
import io.micrometer.core.instrument.simple.SimpleMeterRegistry;
import io.micrometer.registry.otlp.AggregationTemporality;
import io.micrometer.registry.otlp.OtlpConfig;
import io.micrometer.registry.otlp.OtlpMeterRegistry;
import io.opentelemetry.proto.collector.metrics.v1.ExportMetricsServiceRequest;
import io.opentelemetry.proto.metrics.v1.Metric;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.time.Duration;
import java.util.Map;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;
import java.util.zip.GZIPInputStream;
import org.jspecify.annotations.Nullable;
import org.junit.jupiter.api.Test;

class MetricsConfigTest {
  @Test
  void deniesUnexpectedTagsAndValuesBeforeTheyCanBecomeTimeSeries() {
    var registry = new SimpleMeterRegistry();
    try {
      registry
          .config()
          .meterFilter(new MetricsConfig().quipuMetricsFilter(new MetricsProperties(true)));
      registry
          .timer("quipu.ledger.duration", "operation", "account-status", "result", "success")
          .record(Duration.ofMillis(1));
      registry
          .timer("quipu.ledger.duration", "operation", "a-person@example.test", "result", "success")
          .record(Duration.ofMillis(1));
      registry
          .timer(
              "quipu.ledger.duration",
              "operation",
              "account-status",
              "result",
              "failure",
              "id",
              "42")
          .record(Duration.ofMillis(1));
      registry.timer("quipu.unknown", "id", "42").record(Duration.ofMillis(1));
      assertThat(registry.getMeters()).hasSize(1);
    } finally {
      registry.close();
    }
  }

  @Test
  void disabledObservationLeavesHttpMetricsAndDisablesOnlyAddedObservation() {
    var registry = new SimpleMeterRegistry();
    try {
      registry
          .config()
          .meterFilter(new MetricsConfig().quipuMetricsFilter(new MetricsProperties(false)));
      Timer http = registry.timer("http.server.requests");
      http.record(Duration.ofMillis(1));
      registry
          .timer("quipu.ledger.duration", "operation", "account-status", "result", "success")
          .record(Duration.ofMillis(1));
      assertThat(http.count()).isOne();
      assertThat(http.takeSnapshot().histogramCounts()).isEmpty();
      assertThat(registry.getMeters()).hasSize(1);
    } finally {
      registry.close();
    }
  }

  @Test
  void explicitBucketsCountSumAndUnitsReachTheReceiver() throws Exception {
    var received = new LinkedBlockingQueue<byte[]>();
    var server = receiver(received);
    server.start();
    var registry = new PublishingRegistry(config(server.getAddress().getPort()));
    try {
      registry
          .config()
          .meterFilter(new MetricsConfig().quipuMetricsFilter(new MetricsProperties(true)));
      var timer =
          registry.timer("http.server.requests", "uri", "/bff/admin/refunds", "status", "200");
      timer.record(Duration.ofMillis(35));
      timer.record(Duration.ofMillis(1500));
      registry.export();
      byte[] payload = received.poll(3, TimeUnit.SECONDS);
      assertThat(payload).isNotNull();
      Metric metric =
          ExportMetricsServiceRequest.parseFrom(payload).getResourceMetricsList().stream()
              .flatMap(r -> r.getScopeMetricsList().stream())
              .flatMap(s -> s.getMetricsList().stream())
              .filter(m -> m.getName().equals("http.server.requests"))
              .findFirst()
              .orElseThrow();
      assertThat(metric.getUnit()).isEqualTo("milliseconds");
      var point = metric.getHistogram().getDataPoints(0);
      assertThat(point.getCount()).isEqualTo(2);
      assertThat(point.getSum()).isEqualTo(1535);
      assertThat(point.getExplicitBoundsList())
          .containsExactly(10.0, 25.0, 50.0, 75.0, 100.0, 150.0, 250.0, 500.0, 1000.0);
      assertThat(point.getBucketCountsList()).hasSize(10);
      assertThat(point.getBucketCounts(9)).isOne();
      assertThat(point.getBucketCountsList().stream().mapToLong(Long::longValue).sum())
          .isEqualTo(2);
    } finally {
      registry.close();
      server.stop(0);
    }
  }

  private static HttpServer receiver(java.util.concurrent.BlockingQueue<byte[]> received)
      throws java.io.IOException {
    var server =
        HttpServer.create(
            new InetSocketAddress(InetAddress.getByAddress(new byte[] {127, 0, 0, 1}), 0), 0);
    server.createContext(
        "/v1/metrics",
        exchange -> {
          var input = exchange.getRequestBody();
          if ("gzip".equals(exchange.getRequestHeaders().getFirst("Content-Encoding"))) {
            input = new GZIPInputStream(input);
          }
          received.add(input.readAllBytes());
          exchange.sendResponseHeaders(200, -1);
          exchange.close();
        });
    return server;
  }

  private static OtlpConfig config(int port) {
    return new OtlpConfig() {
      @Override
      public @Nullable String get(String key) {
        return null;
      }

      @Override
      public String url() {
        return "http://127.0.0.1:" + port + "/v1/metrics";
      }

      @Override
      public Map<String, String> headers() {
        return Map.of();
      }

      @Override
      public Map<String, String> resourceAttributes() {
        return Map.of("service.name", "test");
      }

      @Override
      public AggregationTemporality aggregationTemporality() {
        return AggregationTemporality.CUMULATIVE;
      }
    };
  }

  private static final class PublishingRegistry extends OtlpMeterRegistry {
    PublishingRegistry(OtlpConfig config) {
      super(config, Clock.SYSTEM);
      stop();
    }

    void export() {
      publish();
    }
  }
}
