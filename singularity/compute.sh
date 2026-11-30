#!/bin/bash

# Default values
num_compute=1
storage_dir="$HOME/armonik/storage"
comm_dir="$HOME/armonik/comm"
logs_dir="$HOME/armonik/logs"
agent_image="docker://dockerhubaneo/armonik_pollingagent:0.41.2"
worker_image="docker://dockerhubaneo/armonik_core_htcmock_test_worker:0.41.2"
worker_cmd="/app/ArmoniK.Samples.HtcMock.Server.dll"
dataplane_ip="127.0.0.1"
wait_containers=false
queue_env="singularity/activemq.env"
extra_env="/dev/null"
node_cache=""
worker_env="/dev/null"

usage() {
  echo "Usage: $0 -n <number_of_compute> -s <storage_directory> -c <communication_directory> -l <logs_directory> -a <agent_image> -w <worker_image> -m <worker_command> -i <dataplane_ip> [-q <queue_env_file>] [-x <extra_env_file>] [-k <node_cache_directory>] [-e <worker_env_file>] [-W]"
  echo "  -n Number of compute nodes"
  echo "  -s Storage directory"
  echo "  -c Communication directory"
  echo "  -l Logs directory"
  echo "  -a Agent image, or the directory of a native agent (polling_agent/ and adapters/ published from ArmoniK.Core,"
  echo "     run with \$DOTNET, default \$WORK_SHARED/install/dotnet-10.0.0/dotnet; needs a native worker)"
  echo "  -w Worker image, or native to run the worker command on the host"
  echo "  -m Worker command"
  echo "  -e Environment file sourced before running a native worker"
  echo "  -i Dataplane IP"
  echo "  -q Queue adapter options as an environment file (default: singularity/activemq.env)"
  echo "  -x Additional agent options as an environment file"
  echo "  -k Data cache shared by all the agents of the node, mounted as their internal cache (default: one per agent)"
  echo "  -W Wait for the containers to exit (required under srun, otherwise they are killed when the step ends)"
  exit 1
}

# Parse short options
while getopts ":n:s:c:l:a:w:m:i:q:x:k:e:W" opt; do
  case $opt in
    n) num_compute="$OPTARG" ;;
    s) storage_dir="$OPTARG" ;;
    c) comm_dir="$OPTARG" ;;
    l) logs_dir="$OPTARG" ;;
    a) agent_image="$OPTARG" ;;
    w) worker_image="$OPTARG" ;;
    m) worker_cmd="$OPTARG" ;;
    i) dataplane_ip="$OPTARG" ;;
    q) queue_env="$OPTARG" ;;
    x) extra_env="$OPTARG" ;;
    k) node_cache="$OPTARG" ;;
    e) worker_env="$OPTARG" ;;
    W) wait_containers=true ;;
    \?) echo "Invalid option: -$OPTARG" >&2; usage ;;
    :) echo "Option -$OPTARG requires an argument." >&2; usage ;;
  esac
done

OBJ_DIR="$storage_dir/local_storage"
# a directory instead of an image: the agent runs on the host, like a native worker, without Singularity
agent_native=false
if [ -d "$agent_image" ]; then
    agent_native=true
    if [ "$worker_image" != native ]; then
        echo "A native agent needs a native worker (same paths on both sides)" >&2
        exit 1
    fi
fi
logs_dir="$logs_dir/$(hostname)"
mkdir -p $OBJ_DIR
mkdir -p $logs_dir

# the agents of the node share one cache (Pollster__InternalCacheFolder=/data/internal), so that the data placed on
# the node by the queue affinity is found by whichever agent runs the task
cache_bind=""
if [ -n "$node_cache" ]; then
    mkdir -p $node_cache
    cache_bind=",$node_cache:/data/internal"
fi

# setup_compute <i>: paths of compute <i> and how its agent mounts them (SOCK_DIR, DATA_DIR, agent_binds,
# agent_contain, paths_env)
setup_compute() {
    local i=$1
    SOCK_DIR="$comm_dir/compute$i/sock"
    DATA_DIR="$comm_dir/compute$i/data"
    mkdir -p $SOCK_DIR
    mkdir -p $DATA_DIR/internal

    if [ "$worker_image" = native ]; then
        # The worker runs on the host: the agent gets the same paths in its container, since it sends the path of
        # the task data folder to the worker
        agent_binds="$SOCK_DIR:$SOCK_DIR,$DATA_DIR:$DATA_DIR,$OBJ_DIR:/local_storage"
        # With --contain (-C) the container gets its own /dev, where binding /dev/shm/... at the same path fails:
        # the agent shares the host /dev (and /tmp) instead
        agent_contain=""
        local internal_cache=$DATA_DIR/internal
        if [ -n "$node_cache" ]; then
            agent_binds="$agent_binds,$node_cache:$node_cache"
            internal_cache=$node_cache
        fi
        # AGENT_SHM_BINDS=false: the paths in /dev/shm are reached through the host /dev the agent shares, without
        # binds of their own, so that the task folders and the cache are one mount (rename and link work across them)
        if [ "${AGENT_SHM_BINDS:-true}" = false ]; then
            agent_binds="$OBJ_DIR:/local_storage"
            local dir
            for dir in $SOCK_DIR $DATA_DIR $node_cache; do
                case $dir in /dev/shm/*) ;; *) agent_binds="$agent_binds,$dir:$dir" ;; esac
            done
        fi
        paths_env=$comm_dir/compute$i/paths.env
        cat > $paths_env <<EOF
ComputePlane__WorkerChannel__Address=$SOCK_DIR/armonik_worker.sock
ComputePlane__AgentChannel__Address=$SOCK_DIR/armonik_agent.sock
Pollster__SharedCacheFolder=$DATA_DIR/shared
Pollster__InternalCacheFolder=$internal_cache
EOF
    else
        agent_binds="$SOCK_DIR:/cache,$DATA_DIR:/data,$OBJ_DIR:/local_storage$cache_bind"
        agent_contain="-C"
        paths_env=/dev/null
    fi
}

start_worker() {
    local i=$1
    if [ "$worker_image" = native ]; then
        # the binary finds its libraries through its rpath; its settings come from the worker environment file
        nohup env ComputePlane__WorkerChannel__Address=$SOCK_DIR/armonik_worker.sock \
                  ComputePlane__AgentChannel__Address=$SOCK_DIR/armonik_agent.sock \
            bash -c "set -a; source $worker_env; set +a; exec $worker_cmd" >> "$logs_dir/worker$i.log" 2>&1 &
    else
        nohup singularity run \
            --env-file singularity/compute.env \
            --bind $SOCK_DIR:/cache,$DATA_DIR:/data \
            -C -e \
            --no-home \
            --no-init \
            $worker_image $worker_cmd >> "$logs_dir/worker$i.log" 2>&1 &
    fi
    echo $! > "$logs_dir/worker$i.pid"
}

start_agent() {
    local i=$1
    if [ "$agent_native" = true ]; then
        # the same settings as in the container, then the paths of the host: adapters of the native agent, object
        # storage folder (bound to /local_storage in the container); env -i as singularity -e
        nohup env -i PATH=/usr/bin:/bin HOME=$HOME \
                  ASPNETCORE_URLS="http://+:5$i" \
                  Amqp__Host=$dataplane_ip \
                  Broker__Endpoint=http://$dataplane_ip:8080 \
                  MongoDB__ConnectionString="mongodb://$dataplane_ip:27017/database?directConnection=true&authSource=admin" \
            bash -c "set -a; source <(cat $queue_env singularity/mongo.env singularity/compute.env ${OBJECT_ENV:-singularity/object-local.env} singularity/agent.env $extra_env $paths_env | sed 's#=/adapters/#=$agent_image/adapters/#'); LocalStorage__Path=$OBJ_DIR; set +a; exec ${DOTNET:-$WORK_SHARED/install/dotnet-10.0.0/dotnet} $agent_image/polling_agent/ArmoniK.Core.Compute.PollingAgent.dll" \
            >> "$logs_dir/agent$i.log" 2>&1 &
        echo $! > "$logs_dir/agent$i.pid"
        return
    fi
    nohup singularity run \
        --bind $agent_binds \
        --env ASPNETCORE_URLS="http://+:5$i" \
        --env Amqp__Host=$dataplane_ip \
        --env Broker__Endpoint=http://$dataplane_ip:8080 \
        --env MongoDB__ConnectionString="mongodb://$dataplane_ip:27017/database?directConnection=true&authSource=admin" \
        --env-file <(cat $queue_env singularity/mongo.env singularity/compute.env ${OBJECT_ENV:-singularity/object-local.env} singularity/agent.env $extra_env $paths_env) \
        $agent_contain -e \
        --no-home \
        --no-init \
        $agent_image /app/ArmoniK.Core.Compute.PollingAgent.dll >> "$logs_dir/agent$i.log" 2>&1 &
    echo $! > "$logs_dir/agent$i.pid"
}

computes=$(seq -f "%03g" $num_compute)

for i in $computes; do
    echo "Starting compute $i ..."
    setup_compute $i
    start_worker $i
done

# An agent gives up after a few seconds without its worker and its liveness check then fails for good. Workers are slow
# to create their socket: up to a minute for a native worker that initializes a runtime or calibrates its hardware,
# several seconds for containerized ones when 80 start at once. The agents start once all the
# workers of the node listen.
deadline=$((SECONDS + 600))
for i in $computes; do
    until [ -S $comm_dir/compute$i/sock/armonik_worker.sock ]; do
        if [ $SECONDS -ge $deadline ]; then
            echo "Timeout waiting for the socket of worker $i on $(hostname)" >&2
            break
        fi
        sleep 2
    done
done
for i in $computes; do
    setup_compute $i
    start_agent $i
done

if [ "$wait_containers" = true ]; then
    # the step is killed at the end of the job: free the RAM of the node cache
    [ -n "$node_cache" ] && case $node_cache in /dev/shm/*) trap "rm -rf $node_cache" EXIT ;; esac
    case $comm_dir in /dev/shm/*) trap "rm -rf $node_cache $comm_dir" EXIT ;; esac
    trap "exit 143" TERM
    wait
fi
