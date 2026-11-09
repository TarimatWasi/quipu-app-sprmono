"""TAR-336: durable local AB/BA/AB focal campaign, no service writes or dependencies."""
import argparse
import hashlib
import json
import os
import platform
import shutil
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

from campaign_analysis import analyze, lines, read_json, run_data

HIDDEN = subprocess.CREATE_NO_WINDOW if os.name == "nt" else 0
HERE = Path(__file__).resolve().parent


def now():
    return datetime.now(timezone.utc).isoformat()


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def save(path, value):
    path = Path(path)
    temporary = path.with_suffix(path.suffix + ".tmp")
    temporary.write_text(json.dumps(value, indent=2) + "\n", encoding="utf-8")
    os.replace(temporary, path)


def call(args, **kwargs):
    return subprocess.run([str(a) for a in args], check=True, creationflags=HIDDEN, **kwargs)


def prepare(repository, java_home, directory):
    repository, java_home, directory = map(lambda p: Path(p).resolve(), (repository, java_home, directory))
    if directory == repository or repository in directory.parents:
        raise ValueError("Evidence must be outside the repository")
    if directory.exists():
        raise ValueError("Campaign directory must be new")
    jar = repository / "target/quipu-app-sprmono-0.0.1-SNAPSHOT.jar"
    prior = read_json(Path.home()/"Downloads/quipu-metrics-TAR-336/functional-summary.json")
    if digest(jar).lower() != prior["cases"]["on"]["jarSha256"].lower():
        raise ValueError("JAR differs from the previously verified artifact")
    if any(p.stat().st_mtime > jar.stat().st_mtime for p in (repository/"src").rglob("*") if p.is_file()):
        raise ValueError("Source changed after the verified JAR was built")
    if not (java_home / "bin/java.exe").is_file():
        raise ValueError("JDK 25 required")
    if subprocess.check_output(["docker","ps","-q"],text=True).strip():
        raise ValueError("Other containers are running; isolate the measurement first")
    directory.mkdir(parents=True)
    shutil.copytree(HERE, directory/"scripts", ignore=shutil.ignore_patterns("__pycache__","*.pyc"))
    shutil.copy2(jar,directory/"app.jar")
    script_hashes = {p.name:digest(p) for p in (directory/"scripts").iterdir() if p.is_file()}
    metadata = {"kind":"overhead-focal-campaign","jira":"TAR-336","createdUtc":now(),"repository":str(repository),
                "javaHome":str(java_home),"jarSha256":digest(directory/"app.jar"),
                "scriptSha256":script_hashes,"platform":platform.platform(),"hostCpuCount":os.cpu_count(),
                "pythonVersion":platform.python_version(),"seed":20261108,
                "order":["off","on","on","off","off","on"],"warmupSeconds":2100,
                "seconds":1800,"ratePerMinute":30,"vus":5,"limit":100,
                "expectedMeasurementNPerVariant":2700,"scope":"B01 only, D-REF, local Docker; not a normal traffic mix",
                "overheadAccepted":False,"runs":[],"state":"prepared"}
    metadata["dockerInfo"] = json.loads(subprocess.check_output(["docker","info","--format","{{json .}}"],text=True))
    # Retain only finite technical host fields, not registry credentials or unrelated configuration.
    metadata["dockerInfo"] = {k:metadata["dockerInfo"].get(k) for k in ("ServerVersion","OSType","Architecture","NCPU","MemTotal","KernelVersion","CgroupVersion")}
    metadata["sourceCommit"] = subprocess.check_output(["git","-C",str(repository),"rev-parse","HEAD"],text=True).strip()
    save(directory/"campaign.json",metadata)
    save(directory/"status.json",{"state":"prepared","updatedUtc":now()})
    return directory


def extract(directory, java_home, log):
    # inspection-lib already comes from the same JAR, extracted by inspect-metrics.ps1.
    call([Path(java_home)/"bin/java.exe","--class-path",str(directory/"inspection-lib/*"),
          HERE/"ExtractResources.java",directory/"otlp",directory/"jvm.ndjson"],stdout=log,stderr=log)


def inspect(directory, java_home, off, log):
    args=["powershell","-NoProfile","-ExecutionPolicy","RemoteSigned","-File",HERE/"inspect-metrics.ps1",
          "-JavaHome",java_home,"-RunDirectory",directory]
    if off: args.append("-ExpectDisabled")
    call(args,stdout=log,stderr=log)
    extract(directory,java_home,log)


def worker(root):
    root=Path(root).resolve()
    manifest=read_json(root/"campaign.json")
    if manifest["state"] != "prepared":
        raise ValueError("A campaign is immutable and cannot be restarted in the same directory")
    manifest.update(state="running",pid=os.getpid(),startedUtc=now())
    save(root/"campaign.json",manifest)
    active=None
    try:
        for index,variant in enumerate(manifest["order"]):
            if (root/"STOP").exists(): raise RuntimeError("Campaign stopped by marker")
            if any(digest(HERE/name)!=sha for name,sha in manifest["scriptSha256"].items()) or digest(root/"app.jar")!=manifest["jarSha256"]:
                raise RuntimeError("Campaign snapshot changed")
            evidence=root/f"run-{index+1:02d}-{variant}"
            args=["powershell","-NoProfile","-ExecutionPolicy","RemoteSigned","-File",HERE/"backend-pilot.ps1",
                  "-JavaHome",manifest["javaHome"],"-SourceRepository",manifest["repository"],
                  "-JarPath",root/"app.jar","-EvidenceDirectory",evidence,"-CancellationPath",root/"STOP",
                  "-CaptureOtlp","-CaptureResources","-RatePerMinute",str(manifest["ratePerMinute"]),
                  "-Vus",str(manifest["vus"]),"-CaseSeconds",str(manifest["seconds"]),
                  "-WarmupSeconds",str(manifest["warmupSeconds"]),"-Limits",str(manifest["limit"])]
            if variant=="off":args.append("-DisableAddedMetrics")
            with (root/f"run-{index+1:02d}-{variant}.log").open("w",encoding="utf-8") as log:
                active=subprocess.Popen([str(a) for a in args],stdout=log,stderr=log,creationflags=HIDDEN)
                warm_checked=False
                started=time.monotonic()
                while active.poll() is None:
                    time.sleep(5)
                    elapsed=0; stage="starting"; run_dir=None
                    dirs=list(evidence.glob("*")) if evidence.exists() else []
                    if len(dirs)==1:
                        run_dir=dirs[0]
                        files=list((run_dir/"refunds-100").glob("*/requests.ndjson"))
                        if files and files[0].stat().st_size:
                            # Console writes whole JSON records; tolerate an incomplete final record while running.
                            text=files[0].read_text(encoding="utf-8-sig").splitlines()
                            rows=[]
                            for line in text:
                                try:rows.append(json.loads(line))
                                except json.JSONDecodeError:pass
                            if rows:
                                elapsed=rows[-1]["elapsedMs"]/1000
                                stage="warmup" if elapsed<manifest["warmupSeconds"] else "measuring"
                                recent=[r for r in rows if r["elapsedMs"]>=rows[-1]["elapsedMs"]-30000]
                                if recent and sum(not r["success"] for r in recent)/len(recent)>.01:
                                    (root/"STOP").write_text("Unexpected errors >1% in 30s",encoding="utf-8")
                                if elapsed>=manifest["warmupSeconds"]+10 and not warm_checked:
                                    inspect(run_dir,manifest["javaHome"],variant=="off",log)
                                    warm=run_data(run_dir,live=True)
                                    save(root/f"warmup-{index+1:02d}.json",{"stable":warm["warm"],"windows":warm["windows"]})
                                    warm_checked=True
                                    if not warm["warm"]:
                                        (root/"STOP").write_text("No stabilization after 15min",encoding="utf-8")
                    save(root/"status.json",{"state":"running","updatedUtc":now(),"run":index+1,
                          "runs":6,"variant":variant,"stage":stage,"elapsedSeconds":round(elapsed),
                          "directory":str(run_dir) if run_dir else None})
                    if time.monotonic()-started > 300+manifest["warmupSeconds"]+manifest["seconds"]:
                        (root/"STOP").write_text("Run exceeded deadline",encoding="utf-8")
                    # Backend observes STOP every second and cleans up all containers that it owns.
                    if (root/"STOP").exists():
                        active.wait(timeout=90)
                if active.returncode:
                    raise RuntimeError(f"Run {index+1} exited {active.returncode}; retained log")
                dirs=list(evidence.iterdir())
                if len(dirs)!=1:raise RuntimeError("Ambiguous run output")
                inspect(dirs[0],manifest["javaHome"],variant=="off",log)
                data=run_data(dirs[0])
                if not data["warm"]:raise RuntimeError("Warmup not stable")
                manifest["runs"].append({"variant":variant,"directory":str(dirs[0].relative_to(root)),"completedUtc":now()})
                save(root/"campaign.json",manifest)
            active=None
        save(root/"status.json",{"state":"analyzing","updatedUtc":now()})
        result=analyze(root)
        manifest.update(state="completed",completedUtc=now(),result=result["gate"])
        save(root/"campaign.json",manifest)
        save(root/"status.json",{"state":"completed","updatedUtc":now(),"result":result["gate"],"analysis":"analysis.json"})
    except Exception as error:
        (root/"STOP").write_text("Campaign aborted; see status.json",encoding="utf-8")
        if active and active.poll() is None:
            try:active.wait(timeout=90)
            except subprocess.TimeoutExpired:active.kill()
        manifest.update(state="aborted",finishedUtc=now(),failure=str(error))
        save(root/"campaign.json",manifest)
        save(root/"status.json",{"state":"aborted","updatedUtc":now(),"reason":str(error),"gate":"not accepted"})
        raise


if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("--worker")
    parser.add_argument("--repository")
    parser.add_argument("--java-home")
    parser.add_argument("--directory")
    args=parser.parse_args()
    if args.worker:worker(args.worker)
    else:print(prepare(args.repository,args.java_home,args.directory))
