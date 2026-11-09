package com.tarimatwasi.quipu.shared.infrastructure.config;

import io.micrometer.core.instrument.Meter;
import io.micrometer.core.instrument.config.MeterFilter;
import io.micrometer.core.instrument.config.MeterFilterReply;
import io.micrometer.core.instrument.distribution.DistributionStatisticConfig;
import java.time.Duration;
import java.util.Objects;
import java.util.Set;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

/** TAR-336: explicit HTTP boundaries, without a percentile histogram or extra Actuator routes. */
@Configuration(proxyBeanMethods = false)
public class MetricsConfig {

  @Bean
  MeterFilter quipuMetricsFilter(MetricsProperties properties) {
    return new MeterFilter() {
      @Override
      public MeterFilterReply accept(Meter.Id id) {
        if (!id.getName().startsWith("quipu.")) {
          return MeterFilterReply.NEUTRAL;
        }
        Set<String> keys =
            switch (id.getName()) {
              case "quipu.storage.duration" -> Set.of("owner", "operation", "result");
              case "quipu.repository.duration", "quipu.ledger.duration" ->
                  Set.of("operation", "result");
              default -> Set.of();
            };
        return properties.enabled()
                && !keys.isEmpty()
                && id.getTags().size() == keys.size()
                && id.getTags().stream().allMatch(tag -> keys.contains(tag.getKey()))
                && validValues(id)
            ? MeterFilterReply.NEUTRAL
            : MeterFilterReply.DENY;
      }

      @Override
      public DistributionStatisticConfig configure(
          Meter.Id id, DistributionStatisticConfig config) {
        if (!properties.enabled() || !id.getName().equals("http.server.requests")) {
          return config;
        }
        return DistributionStatisticConfig.builder()
            .percentilesHistogram(false)
            .serviceLevelObjectives(
                nanos(10),
                nanos(25),
                nanos(50),
                nanos(75),
                nanos(100),
                nanos(150),
                nanos(250),
                nanos(500),
                nanos(1000))
            .build()
            .merge(config);
      }
    };
  }

  private static double nanos(long milliseconds) {
    return (double) Duration.ofMillis(milliseconds).toNanos();
  }

  private static boolean validValues(Meter.Id id) {
    if (!Set.of("success", "failure").contains(Objects.toString(id.getTag("result"), ""))) {
      return false;
    }
    String operation = Objects.toString(id.getTag("operation"), "");
    return switch (id.getName()) {
      case "quipu.storage.duration" ->
          Set.of("payment", "guest", "contract").contains(Objects.toString(id.getTag("owner"), ""))
              && Set.of("put", "delete", "sign").contains(operation);
      case "quipu.repository.duration" ->
          Set.of("find-by-id", "find-all-by-contract", "find-all-by-contracts", "find-all-by-stays")
              .contains(operation);
      case "quipu.ledger.duration" -> operation.equals("account-status");
      default -> false;
    };
  }
}
