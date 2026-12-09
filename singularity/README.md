# ArmoniK on Jean Zay (Singularity + Slurm)

Scripts to run ArmoniK (core 0.41.2) with the HtcMock sample on the Jean Zay supercomputer, without Kubernetes:
MongoDB and ActiveMQ run as plain processes, the ArmoniK components run as Singularity containers or, as an option,
natively on the host.

## Prerequisites

Everything is installed once per project under `$WORK_SHARED`, the shared work directory of the project, and the jobs
read it from there. Compute nodes have no internet access: download and build on a login node.

| What                                    | Where                                           | Needed for               |
|-----------------------------------------|-------------------------------------------------|--------------------------|
| ArmoniK images (`.sif`)                 | `$WORK_SHARED/images`, copied to `$SINGULARITY_ALLOWED_DIR` | every job    |
| MongoDB, mongosh, ActiveMQ, Java        | `$WORK_SHARED/install`                          | every job                |
| Redis                                   | `$WORK_SHARED/install/redis-7.2.7/prefix`       | `OBJECT=redis`           |
| .NET runtime                            | `$WORK_SHARED/install/dotnet-10.0.0`            | `AGENT_NATIVE`           |
| Native agent                            | `$WORK_SHARED/install/armonik-core/<version>`   | `AGENT_NATIVE`           |
| Native worker                           | anywhere, given by `WORKER_CMD`                 | `WORKER_IMAGE=native`    |

The versions and directory names are fixed in the scripts (`deploy.slurm.sh`, `redis-start.sh`, `compute.sh`):
installing another version means changing them there. `run.local.sh` and `cleanup.sh` read the binaries from
`$HOME/install` instead.

### Container images

Images are built as `.sif` files on a login node, then added to the container manager so that they land in
`$SINGULARITY_ALLOWED_DIR`, the only place Singularity runs images from on Jean Zay (copies are per user: each user
runs `idrcontmgr cp` for the images they use). `build-images.sh` does both for every image of a tag, and retries the
pulls, since Docker Hub sometimes answers `Forbidden` while pulling a layer:

```bash
bash singularity/build-images.sh 0.41.2
```

| Image                                                                         | Used by                                   |
|-------------------------------------------------------------------------------|-------------------------------------------|
| `armonik_control`                                                             | every job (`ARMONIK_VERSION`)             |
| `armonik_pollingagent`                                                        | agents in containers (`AGENT_VERSION`)    |
| `armonik_core_broker`                                                         | `QUEUE=broker` (`BROKER_VERSION`)         |
| `armonik_core_htcmock_test_worker`, `armonik_core_htcmock_test_client`        | HtcMock worker and client                 |
| `armonik_core_bench_test_worker`, `armonik_core_bench_test_client`            | not used here, built for other job scripts |

The released versions, such as 0.41.2, have no broker image and their agents no broker adapter: `QUEUE=broker` needs
images built from the `feat/broker` branch of ArmoniK.Core (tags `0.42.0-featbroker.*`). A tag that lacks one of the
images only prints `FAILED <image>`.

### MongoDB, ActiveMQ and Java

`deploy.slurm.sh` expects these exact directories in `$WORK_SHARED/install`, extracted from the archives:

```bash
cd $WORK_SHARED/install
wget https://fastdl.mongodb.org/linux/mongodb-linux-x86_64-rhel93-8.2.2.tgz             # RedHat 9 build
wget https://downloads.mongodb.com/compass/mongosh-2.5.10-linux-x64.tgz                 # MongoDB Shell
wget https://archive.apache.org/dist/activemq/6.2.0/apache-activemq-6.2.0-bin.tar.gz    # links of the download page are dead
wget https://download.oracle.com/java/21/archive/jdk-21.0.8_linux-x64_bin.tar.gz        # Java of ActiveMQ
for archive in *.tgz *.tar.gz; do tar xf $archive; done
```

### Redis (`OBJECT=redis`)

Redis is built from source with the compilers of the login node, and installed in `prefix/` inside its source tree:

```bash
cd $WORK_SHARED/install
wget https://download.redis.io/releases/redis-7.2.7.tar.gz
tar xf redis-7.2.7.tar.gz
cd redis-7.2.7
make -j 8 > build.log && make PREFIX=$PWD/prefix install >> build.log
```

### Native agent (`AGENT_NATIVE`)

A native agent is the polling agent of ArmoniK.Core and its adapters, published with `dotnet publish`, run by the
ASP.NET Core runtime 10.0 (which includes the .NET runtime). Only the runtime is installed on Jean Zay:

```bash
mkdir -p $WORK_SHARED/install/dotnet-10.0.0 && cd $WORK_SHARED/install
wget https://builds.dotnet.microsoft.com/dotnet/aspnetcore/Runtime/10.0.0/aspnetcore-runtime-10.0.0-linux-x64.tar.gz
tar xf aspnetcore-runtime-10.0.0-linux-x64.tar.gz -C dotnet-10.0.0
```

`DOTNET` overrides the path of the `dotnet` command. The agent is published on a machine with the .NET 10 SDK, from an
ArmoniK.Core checkout, in the layout of the agent image (`polling_agent/`, `adapters/queue/<name>/`,
`adapters/object/<name>/`), then copied to Jean Zay. Publish the adapters the deployment uses: `Amqp` (ActiveMQ),
`Broker` (only on `feat/broker`), `LocalStorage` and `Redis`:

```bash
version=0.42.0-native.sha.$(git rev-parse --short=8 HEAD)
out=/tmp/armonik-core/$version
opts="-c Release /p:UseAppHost=false"
dotnet publish Compute/PollingAgent/src/ArmoniK.Core.Compute.PollingAgent.csproj $opts -o $out/polling_agent
dotnet publish Adaptors/Amqp/src/ArmoniK.Core.Adapters.Amqp.csproj $opts -o $out/adapters/queue/amqp
dotnet publish Adaptors/Broker/src/ArmoniK.Core.Adapters.Broker.csproj $opts -o $out/adapters/queue/broker
dotnet publish Adaptors/LocalStorage/src/ArmoniK.Core.Adapters.LocalStorage.csproj $opts -o $out/adapters/object/local_storage
dotnet publish Adaptors/Redis/src/ArmoniK.Core.Adapters.Redis.csproj $opts -o $out/adapters/object/redis
echo $version > $out/VERSION
```

Copy `$out` to `$WORK_SHARED/install/armonik-core/` on Jean Zay (`scp -r`, `rsync`): a non-interactive ssh does not
define `$WORK_SHARED`, so give its full path.

The agent then runs with `AGENT_NATIVE=$WORK_SHARED/install/armonik-core/<version>`. The control plane and the broker
stay in containers (`ARMONIK_VERSION`, `BROKER_VERSION`): use images built from the same ArmoniK.Core commit, or one
whose protocol matches.

### Native worker (`WORKER_IMAGE=native`)

Any program that implements the ArmoniK worker API: `compute.sh` gives it `ComputePlane__WorkerChannel__Address` and
`ComputePlane__AgentChannel__Address`, the paths of its Unix sockets, and runs `WORKER_CMD` under bash after exporting
the variables of `WORKER_ENV`. The binary must find its libraries without modules, through its rpath or
`LD_LIBRARY_PATH` in `WORKER_ENV`, and the agents only start once every worker of the node listens on its socket.

### Slurm output directory

The Slurm output goes to `logs/ArmoniK<job id>.out`, relative to the submission directory, and Slurm does not create
it: `mkdir -p $WORK_SHARED/Projets/logs` once.

## Usage

Submit from `$WORK_SHARED/Projets`, in a login shell: `sbatch` hands the environment of the submitting shell over to
the job, which needs `$WORK_SHARED` and the `module` command. The scripts set no Slurm account, so pass your project's
CPU account (`<project>@cpu`) on the command line:

```bash
cd $WORK_SHARED/Projets
sbatch -A <project>@cpu singularity/run.slurm.sh
```

Both job scripts source `deploy.slurm.sh`: the first node runs ActiveMQ, MongoDB, the control plane and 20 computes;
every other node runs 80 computes through `srun` (`NUM_COMPUTE_FIRST`, `NUM_COMPUTE_OTHERS`). The client starts once the control plane and all the agents are
ready (`wait-ready.sh`).

`run.local.sh` runs everything on a single machine, `cleanup.sh` stops it.

### Test scenarios

`test.slurm.sh` deploys ArmoniK once and runs the HtcMock scenarios given as arguments, `a-smoke b-compute c-data` by
default:

```bash
sbatch -A <project>@cpu singularity/test.slurm.sh                  # functional tests
sbatch -A <project>@cpu singularity/test.slurm.sh a-smoke d-bench  # throughput benchmark, a-smoke warms up
```

| Scenario    | What it checks                                                                                              |
|-------------|-------------------------------------------------------------------------------------------------------------|
| `a-smoke`   | 500 instantaneous tasks, with the default client options of `htcmock.env`                                   |
| `b-compute` | 2000 tasks really waiting for their computation time, 30 min spread over all the agents                     |
| `c-data`    | 1 MiB outputs and 10 MiB of memory per task, the outputs go through the object storage shared by the nodes |
| `d-bench`   | 20000 instantaneous tasks, so that the graph generation and the tail become negligible                     |

A scenario `<name>` is the client configuration `scenarios/<name>.env` (`a-smoke` uses `htcmock.env`), so adding one
only takes a new file. Each one is stopped after 300 s. The client checks its result, and the Slurm output ends with
a summary: PASS/FAIL with the throughput of each session, the number of tasks per session and status in MongoDB, the
number of tasks per node, the data cache counters of the agents summed per node and, with the broker, its affinity
counters.

HtcMock ignores some of its options unless told otherwise: `EnableFastCompute`, `EnableSmallOutput` and
`EnableUseLowMem` default to `true`, which makes the tasks ignore `TotalCalculationTime`, `DataSize` (in bytes) and
`MemorySize` (in KiB). Set them to `false` to really wait, output data or allocate memory.

### Data and logs

MongoDB and ActiveMQ keep their data in `/dev/shm` on the first node, that is in RAM: compute nodes have no local disk,
`/tmp` is a 150 MB tmpfs and Lustre makes every fsync a network round trip. The data is lost, and removed, when the
job ends. `DB_DIR` and `ACTIVEMQ_DATA` override the locations, e.g.
`sbatch --export=ALL,DB_DIR=$WORK_SHARED/armonik/db ...`; directories outside `/dev/shm` are kept. By default the
object storage stays on Lustre (`$JOBSCRATCH`) since the agents of every node read and write it (see `OBJECT=redis`
below).

Logs are written to `$WORK_SHARED/armonik/<job id>/logs`:

- one sub-directory per node with the logs of the control plane, agents and workers;
- one sub-directory per scenario with its `client.log` (`client.log` at the top for `run.slurm.sh`);
- `mongodb.log`, `activemq.log` (copied at the end of the job) and, for the test job, `top-services.log` which samples
  the CPU usage of MongoDB, ActiveMQ and the control plane;
- for the test job, `metrics/` with the Prometheus metrics of the broker and of every agent, read at the end of the job.

### Queue, storage and agents

The settings of the deployment are environment variables documented at the top of `deploy.slurm.sh`, passed with
`sbatch --export=ALL,NAME=value,...`. The main ones:

- `QUEUE=broker` replaces ActiveMQ by the ArmoniK Broker (`broker-start.sh`, `broker.env`); `BROKER_AFFINITY` sends a
  task preferably to a node that holds its inputs, and every other `BROKER_*` variable is passed to the broker server.
- `NODE_CACHE` and `CACHE_EVICTION` give the agents of a node one data cache in `/dev/shm`, emptied beyond the given
  fraction of `/dev/shm`.
- `WORKER_IMAGE=native` runs a worker built on the host (`WORKER_CMD`, environment `WORKER_ENV`) instead of an image;
  the workers start before the agents, since an agent whose worker is not up yet fails its health check for good.
  `AGENT_NATIVE` then runs the agent from a directory published with `dotnet publish` from ArmoniK.Core, without
  image; `AGENT_SHM_BINDS=false` keeps its folders and the cache on one mount, so that outputs are moved, not copied.
- `OBJECT=redis` keeps the object storage in a Redis Cluster in the RAM of the nodes (`redis-start.sh`,
  `object-redis.env`), without persistence: `REDIS_INSTANCES` per node (default 4) of `REDIS_MEMORY` each (default
  `12gb`). The data of the whole session must fit, since nothing is deleted before its end. The cluster uses the IPv4 address of each node: `getent hosts` may return an IPv6 link-local address.
- `AGENT_CHUNK` sets the size of the chunks in which the agents write their outputs to the object storage.
- `AGENT_GC=workstation` runs the agents with the workstation garbage collector of .NET. The default server collector
  starts one collection thread per CPU of the node in every agent, and these threads run on the cores of the workers
  too. `AGENT_GC_HEAPS` instead limits the number of heaps and threads of the server collector.
- `AGENT_VERSION` and `BROKER_VERSION` override the image tag of the agents or of the broker alone, e.g. to pair a
  local build with published images.

### Upgrading ArmoniK

Build and copy the images of the new version, set `ARMONIK_VERSION` in `deploy.slurm.sh`, and update the default
images of `compute.sh`, `control.sh` and `client-htcmock.sh` (used by `run.local.sh`).

## Known pitfalls

- Under `srun`, the step ends when `compute.sh` returns and Slurm kills its containers: `compute.sh -W` waits for them.
- An `srun` step only gets the CPUs it asks for: `--cpus-per-task` gives it the whole node.
- Each .NET process watches its configuration files with inotify, and nodes limit a user to 128 instances: file
  watching is disabled in `compute.env`.
- Every thread that is not a worker thread (agents, garbage collector, broker, services) slows the compute down when
  it runs on the hyperthread of a worker core. Native workers with many cores per process need `AGENT_GC=workstation`,
  and the services must be bound to the cores the workers leave free (`taskset`).
