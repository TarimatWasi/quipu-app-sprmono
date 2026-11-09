import io.opentelemetry.proto.collector.metrics.v1.ExportMetricsServiceRequest;
import io.opentelemetry.proto.common.v1.KeyValue;
import io.opentelemetry.proto.metrics.v1.Metric;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;

/** TAR-336: inspects the real exporter payloads without printing labels or request data. */
class InspectMetrics {
  public static void main(String[] args) throws Exception {
    boolean added = Boolean.parseBoolean(args[1]);
    Set<String> names = new HashSet<>();
    int payloads = 0;
    boolean http = false, histogram = false, repository = false;
    try (var paths = Files.list(Path.of(args[0]))) {
      for (var path : paths.filter(p -> p.toString().endsWith(".pb")).toList()) {
        payloads++;
        var request = ExportMetricsServiceRequest.parseFrom(Files.readAllBytes(path));
        for (var resource : request.getResourceMetricsList()) {
          for (var scope : resource.getScopeMetricsList()) {
            for (var metric : scope.getMetricsList()) {
              names.add(metric.getName());
              inspectLabels(metric);
              if (metric.getName().equals("http.server.requests")) {
                if (!metric.getUnit().equals("milliseconds")) fail("HTTP unit changed");
                if (metric.hasHistogram()) {
                  for (var point : metric.getHistogram().getDataPointsList()) {
                    if (added) {
                      if (!point.getExplicitBoundsList().equals(List.of(10.0,25.0,50.0,75.0,100.0,150.0,250.0,500.0,1000.0)))
                        fail("Unexpected histogram boundaries: " + point.getExplicitBoundsList());
                      if (point.getBucketCountsCount() != 10) fail("Overflow bucket missing");
                      histogram = true;
                    } else if (point.getExplicitBoundsCount() != 0) {
                      fail("Off switch retained explicit buckets: " + point.getExplicitBoundsList());
                    }
                    if (point.getCount() > 0) http = true;
                  }
                }
                for (var point : metric.getSummary().getDataPointsList()) if (point.getCount() > 0) http = true;
              }
              if (metric.getName().equals("quipu.repository.duration")) {
                for (var point : metric.getSummary().getDataPointsList()) if (point.getCount() > 0) repository = true;
                for (var point : metric.getHistogram().getDataPointsList()) if (point.getCount() > 0) repository = true;
              }
            }
          }
        }
      }
    }
    long custom = names.stream().filter(n -> n.startsWith("quipu."))
        .map(n -> n.endsWith(".max") ? n.substring(0,n.length()-4) : n).distinct().count();
    boolean jvm = names.stream().anyMatch(n -> n.startsWith("jvm."));
    boolean hikari = names.stream().anyMatch(n -> n.startsWith("hikaricp."));
    if (!http || !jvm || !hikari) fail("Existing HTTP/JVM/Hikari observations missing");
    if (added && (!histogram || !repository || custom != 3)) fail("Added observations missing");
    if (!added && (histogram || custom != 0)) fail("Off switch did not remove added observations");
    System.out.printf(Locale.ROOT,
        "{\"payloads\":%d,\"metricNames\":%d,\"customNames\":%d,\"http\":%b,\"histogram\":%b,\"repositoryRecorded\":%b,\"jvm\":%b,\"hikari\":%b}%n",
        payloads,names.size(),custom,http,histogram,repository,jvm,hikari);
  }

  private static void inspectLabels(Metric metric) {
    boolean application = metric.getName().startsWith("quipu.") || metric.getName().equals("http.server.requests");
    for (var point : metric.getHistogram().getDataPointsList()) check(point.getAttributesList(),application);
    for (var point : metric.getSummary().getDataPointsList()) check(point.getAttributesList(),application);
    for (var point : metric.getGauge().getDataPointsList()) check(point.getAttributesList(),application);
    for (var point : metric.getSum().getDataPointsList()) check(point.getAttributesList(),application);
  }

  private static void check(List<KeyValue> labels, boolean application) {
    for (var label : labels) {
      String key = label.getKey();
      String value = label.getValue().getStringValue();
      // JVM memory pools already have a finite technical "id" label; never a user ID.
      if ((application && key.equals("id")) || Set.of("sid","email","document","key","url").contains(key)
          || value.contains("@") || (key.equals("uri") && value.contains("?")))
        fail("A sensitive or raw label reached OTLP");
    }
  }

  private static void fail(String message) { throw new IllegalStateException(message); }
}
