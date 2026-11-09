"""TAR-336: local focal experiment. Standard library only; raw samples are authoritative."""
import argparse
import json
import math
import random
from collections import Counter
from datetime import datetime
from pathlib import Path
from statistics import mean, median


def read_json(path):
    return json.loads(Path(path).read_text(encoding="utf-8-sig"))


def lines(path, live=False):
    text=Path(path).read_text(encoding="utf-8-sig")
    records=text.splitlines()
    if live and text and not text.endswith("\n"):
        records=records[:-1]
    return [json.loads(s) for s in records if s.strip()]


def epoch(value):
    return datetime.fromisoformat(value.replace("Z", "+00:00")).timestamp()


def quantile(values, p):
    """Nearest rank, including p99. No interpolation across sparse observations."""
    if not values:
        raise ValueError("Empty distribution")
    return sorted(values)[max(0, math.ceil(len(values) * p) - 1)]


def distribution(points, duration, block_seconds=10):
    """Keep empty temporal blocks; resampling only occupied blocks would hide outages."""
    blocks = math.ceil(duration / block_seconds)
    samples = sorted((value, min(blocks - 1, int(second // block_seconds)))
                     for second, value in points if 0 <= second < duration)
    if not samples:
        raise ValueError("No observations in the measurement interval")
    return samples, blocks


def resample(dist, rng):
    samples, blocks = dist
    weights = Counter(rng.randrange(blocks) for _ in range(blocks))
    return [(value, weights[block]) for value, block in samples if weights[block]]


def weighted_quantile(weighted, p):
    weighted = sorted(weighted)
    rank = math.ceil(sum(weight for _, weight in weighted) * p)
    if rank == 0:
        raise ValueError("Bootstrap produced an empty distribution")
    total = 0
    for value, weight in weighted:
        total += weight
        if total >= rank:
            return value
    raise AssertionError("Invalid weighted quantile")


def compare(pairs, p, repetitions=10000, seed=20261108):
    """Paired run clusters, independently resampled 10s blocks within each run.

    For a single pair only temporal blocks are resampled. For the pooled estimate,
    pair clusters are also resampled. Quantiles always use pooled raw observations,
    never the average of per-run percentiles. Only three pairs: limited inference.
    """
    rng = random.Random(seed)
    base = [v for a, _ in pairs for v, _ in a[0]]
    variant = [v for _, b in pairs for v, _ in b[0]]
    estimates = {"off": quantile(base, p), "on": quantile(variant, p)}
    if estimates["off"] <= 0:
        raise ValueError("Nonpositive control quantile")
    ratios, off_q, on_q = [], [], []
    for _ in range(repetitions):
        selected = [rng.randrange(len(pairs)) for _ in pairs] if len(pairs) > 1 else [0]
        a, b = [], []
        for index in selected:
            a.extend(resample(pairs[index][0], rng))
            b.extend(resample(pairs[index][1], rng))
        aq, bq = weighted_quantile(a, p), weighted_quantile(b, p)
        off_q.append(aq)
        on_q.append(bq)
        ratios.append(bq / aq)
    return {**estimates, "ratio": estimates["on"] / estimates["off"],
            "ratioCI95": [quantile(ratios, .025), quantile(ratios, .975)],
            "offCI95": [quantile(off_q, .025), quantile(off_q, .975)],
            "onCI95": [quantile(on_q, .025), quantile(on_q, .975)]}


def stable(values):
    return len(values) == 3 and all(math.isfinite(v) and v >= 0 for v in values) and (
        max(values) == 0 or (min(values) > 0 and max(values) / min(values) <= 1.10))


def growing(values):
    return len(values) == 3 and values[0] < values[1] < values[2] and values[2] > values[0] * 1.10


def run_data(directory, live=False):
    directory = Path(directory)
    manifests = list((directory / "refunds-100").glob("*/manifest.json"))
    if len(manifests) != 1:
        raise ValueError("Exactly one runner invocation is required")
    runner = read_json(manifests[0])
    rows = lines(manifests[0].parent / "requests.ndjson",live)
    if not rows or any("elapsedMs" not in r for r in rows):
        raise ValueError("Monotonic elapsed time is required")
    origin = median(epoch(r["timestamp"]) - r["elapsedMs"] / 1000 for r in rows)
    if max(abs(epoch(r["timestamp"])-r["elapsedMs"]/1000-origin) for r in rows) > 1:
        raise ValueError("Wall clock and monotonic clock drifted by more than 1s")
    config = runner["config"]
    warmup, duration = config["warmupSeconds"], config["seconds"]
    resources = lines(directory / "resources.ndjson",live)
    # A gap caused by suspend or a stalled monitor invalidates the experiment.
    timestamps = [epoch(r["timestamp"]) for r in resources]
    if len(timestamps) < 2 or max(b-a for a, b in zip(timestamps, timestamps[1:])) > 10:
        raise ValueError("Missing resource observations or host suspension")
    cpu = []
    for a, b in zip(resources, resources[1:]):
        seconds = epoch(b["timestamp"]) - epoch(a["timestamp"])
        if seconds <= 0 or b["cpuUsageUsec"] < a["cpuUsageUsec"]:
            raise ValueError("CPU counter reset or clock moved")
        cpu.append((epoch(b["timestamp"])-origin,
                    (b["cpuUsageUsec"]-a["cpuUsageUsec"])/1e6/seconds))
    windows = []
    jvm = lines(directory / "jvm.ndjson")
    for start in (warmup-180, warmup-120, warmup-60):
        requests = [r for r in rows if start <= r["elapsedMs"]/1000 < start+60]
        cpus = [v for t, v in cpu if start <= t < start+60]
        heap = [r["heapBytes"] for r in jvm if start <= r["epochMs"]/1000-origin < start+60]
        compilation = [r["compilationValue"] for r in jvm
                       if r["hasCompilation"] and start <= r["epochMs"]/1000-origin < start+60]
        if not requests or not cpus or not heap or len(compilation) < 2:
            raise ValueError("Incomplete stabilization windows")
        windows.append({"startSeconds": start, "rps":len(requests)/60,
                        "p95Ms":quantile([r["latencyMs"] for r in requests],.95),
                        "cpuCores":mean(cpus), "heapMedianBytes":median(heap),
                        "compilationDelta":compilation[-1]-compilation[0]})
    warm = warmup >= 300 and all(stable([w[k] for w in windows]) for k in ("rps","p95Ms","cpuCores"))
    warm = warm and not any(growing([w[k] for w in windows]) for k in ("heapMedianBytes","compilationDelta"))
    expected = [r for r in rows if r["phase"] == "measure"]
    measured = [r for r in expected if r["success"] and r["status"] == r["expectedStatus"]]
    latency = distribution([(r["elapsedMs"]/1000-warmup,r["latencyMs"]) for r in measured],duration)
    rss = distribution([(epoch(r["timestamp"])-origin-warmup,r["rssKiB"]) for r in resources],duration)
    return {"runner":runner,"directory":str(directory),"warm":warm,"windows":windows,
            "latency":latency,"rss":rss,"n":len(measured),"errors":len(expected)-len(measured),
            "expected":len(expected),"duration":duration,"rate":config["ratePerMinute"],
            "warmup":warmup,"cpu":cpu,"resources":resources,"origin":origin}


def analyze(campaign, repetitions=10000):
    campaign = Path(campaign)
    manifest = read_json(campaign / "campaign.json")
    runs = [run_data(campaign / r["directory"]) for r in manifest["runs"]]
    issues = []
    if len(runs) != 6 or [r["variant"] for r in manifest["runs"]] != ["off","on","on","off","off","on"]:
        raise ValueError("Three complete alternating pairs AB/BA/AB are required")
    fixtures, jars, configurations = [], [], []
    for index, r in enumerate(runs):
        env = read_json(Path(r["directory"]) / "manifest.json")
        if env["addedMetricsEnabled"] != (manifest["runs"][index]["variant"]=="on"):
            issues.append(f"run {index+1}: wrong instrumentation variant")
        jars.append(env["jarSha256"])
        fixtures.append(read_json(Path(r["directory"]) / "fixture-manifest.json"))
        configurations.append(r["runner"]["config"])
        if r["runner"].get("exitCode") != 0 or env.get("functionalValidation") != "passed" or env["backend"]["oomKilled"] != "false":
            issues.append(f"run {index+1}: functional or process failure")
        if not r["warm"]: issues.append(f"run {index+1}: warmup not stable")
        if r["duration"] < 900: issues.append(f"run {index+1}: measurement below 15min")
        if r["errors"]: issues.append(f"run {index+1}: unexpected responses")
        generator = [g for g in lines(Path(r["directory"])/"generator.ndjson")
                     if r["warmup"] <= epoch(g["timestamp"])-r["origin"] < r["warmup"]+r["duration"]]
        if len(generator)<10 or quantile([g["cpuPercent"] for g in generator],.95)>=90:
            issues.append(f"run {index+1}: generator observations missing or CPU saturated")
        summary = read_json(next((Path(r["directory"]) / "refunds-100").glob("*/summary.json")))
        if summary.get("metrics",{}).get("dropped_iterations",{}).get("values",{}).get("count",0):
            issues.append(f"run {index+1}: dropped iterations")
        if r["n"] < r["rate"]*r["duration"]/60*.99: issues.append(f"run {index+1}: offered/completed mismatch")
    if len(set(jars)) != 1 or any(f != fixtures[0] for f in fixtures) or any(c != configurations[0] for c in configurations):
        issues.append("Artifact, fixture or workload changed")
    by_variant = {v:[r for r, meta in zip(runs,manifest["runs"]) if meta["variant"]==v] for v in ("off","on")}
    n = {v:sum(r["n"] for r in rs) for v,rs in by_variant.items()}
    if min(n.values()) < 2000: issues.append("Fewer than 2000 successful requests per variant")
    pairs = []
    for start in (0,2,4):
        a,b=runs[start:start+2]
        if manifest["runs"][start]["variant"]=="on": a,b=b,a
        pairs.append((a,b))
    result = {"scope":"B01 refunds limit=100; D-REF; 0.5RPS; local Docker only",
              "seed":20261108,"blockSeconds":10,"bootstrapRepetitions":repetitions,
              "n":n,"issues":issues,"warmup":[r["windows"] for r in runs],
              "p99Reliable":min(n.values())>=10000,"gate":"inconclusive",
              "method":"nearest rank; independent time blocks within paired runs; pooled bootstrap also resamples pair clusters"}
    result["resources"]=[]
    for r,meta in zip(runs,manifest["runs"]):
        samples=[s for s in r["resources"] if r["warmup"] <= epoch(s["timestamp"])-r["origin"] < r["warmup"]+r["duration"]]
        cpu_seconds=(samples[-1]["cpuUsageUsec"]-samples[0]["cpuUsageUsec"])/1e6
        throttled=(samples[-1]["cpuThrottledUsec"]-samples[0]["cpuThrottledUsec"])/1e6
        result["resources"].append({"variant":meta["variant"],"n":r["n"],"errors":r["errors"],
                                    "cpuSeconds":cpu_seconds,"cpuSecondsPerSuccess":cpu_seconds/r["n"],
                                    "throttledSeconds":throttled,"rssSamples":len(samples),
                                    "completedRps":r["n"]/r["duration"]})
    for key,p in (("latencyP95Ms",.95),("rssP99KiB",.99)):
        distributions = [(a["latency" if key.startswith("latency") else "rss"], b["latency" if key.startswith("latency") else "rss"]) for a,b in pairs]
        result[key] = {"pooled":compare(distributions,p,repetitions),
                       "pairs":[compare([pair],p,repetitions,20261108+i) for i,pair in enumerate(distributions)]}
    latency=result["latencyP95Ms"]["pooled"]
    for v in ("off","on"):
        if (latency[v+"CI95"][1]-latency[v+"CI95"][0])/latency[v]>.10:
            issues.append(f"{v}: p95 CI wider than 10%")
    bounds=[s["ratioCI95"][1] for key in ("latencyP95Ms","rssP99KiB") for s in [result[key]["pooled"],*result[key]["pairs"]]]
    if not issues and all(b<=1.05 for b in bounds): result["gate"]="accepted_for_this_focal_workload_only"
    if any(result[key]["pooled"]["ratioCI95"][0]>1.05 for key in ("latencyP95Ms","rssP99KiB")):
        result["gate"]="regression_observed" if not issues else "inconclusive_with_possible_regression"
    (campaign/"analysis.json").write_text(json.dumps(result,indent=2)+"\n",encoding="utf-8")
    return result


if __name__ == "__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("campaign")
    args=parser.parse_args()
    print(json.dumps(analyze(args.campaign),indent=2))
