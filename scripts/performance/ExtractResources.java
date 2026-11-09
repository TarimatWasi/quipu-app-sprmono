import io.opentelemetry.proto.collector.metrics.v1.ExportMetricsServiceRequest;
import java.nio.file.*;
import java.util.*;

/** TAR-336: finite JVM fields from existing OTLP, no labels or resource attributes in output. */
class ExtractResources {
  public static void main(String[] args) throws Exception {
    var rows = new TreeMap<Long,double[]>();
    try (var paths = Files.list(Path.of(args[0]))) {
      for (var path : paths.filter(p -> p.toString().endsWith(".pb")).toList()) {
        var request = ExportMetricsServiceRequest.parseFrom(Files.readAllBytes(path));
        long timestamp = 0; double heapBytes = 0, compilation = 0; boolean hasCompilation = false;
        for (var resource : request.getResourceMetricsList())
          for (var scope : resource.getScopeMetricsList())
            for (var metric : scope.getMetricsList()) {
              if (metric.getName().equals("jvm.memory.used")) {
                for (var point : metric.getGauge().getDataPointsList()) {
                  boolean heap = point.getAttributesList().stream().anyMatch(a -> a.getKey().equals("area") && a.getValue().getStringValue().equals("heap"));
                  if (heap) { heapBytes += point.hasAsInt() ? point.getAsInt() : point.getAsDouble(); timestamp = Math.max(timestamp, point.getTimeUnixNano()/1_000_000L); }
                }
              }
              if (metric.getName().equals("jvm.compilation.time")) {
                for (var point : metric.getSum().getDataPointsList()) {
                  if (!metric.getSum().getAggregationTemporality().name().equals("AGGREGATION_TEMPORALITY_CUMULATIVE")) throw new IllegalStateException("Compilation counter must be cumulative");
                  compilation += point.hasAsInt() ? point.getAsInt() : point.getAsDouble(); hasCompilation = true;
                }
              }
            }
        if (timestamp > 0) rows.put(timestamp,new double[]{heapBytes,compilation,hasCompilation ? 1 : 0});
      }
    }
    // Sum all heap pools within each export, even when their timestamps differ slightly.
    var lines = new ArrayList<String>();
    for (var entry : rows.entrySet()) {
      var v=entry.getValue();
      lines.add(String.format(Locale.ROOT,"{\"epochMs\":%d,\"heapBytes\":%.0f,\"compilationValue\":%.6f,\"hasCompilation\":%s}",entry.getKey(),v[0],v[1],v[2]>0));
    }
    Files.write(Path.of(args[1]),lines);
    System.out.println("JVM observations: " + lines.size());
  }
}
