# Deploys ArmoniK over the nodes of the Slurm allocation and waits for it to be ready.
# Sourced by the job scripts, which must be submitted from the directory that contains singularity/.
#
# Settings (environment, e.g. sbatch --export=ALL,QUEUE=broker,...):
#   ARMONIK_VERSION     image tag of control plane, agents and HtcMock sample (default 0.41.2)
#   AGENT_VERSION       image tag of the agents (default ARMONIK_VERSION), e.g. to test a local build of the agent alone
#   BROKER_VERSION      image tag of the broker (default ARMONIK_VERSION), e.g. to pair a local build of the agents
#                       and control plane with a published broker
#   QUEUE               activemq (default) or broker (ArmoniK Broker, needs a version that ships its adapter)
#   BROKER_AFFINITY     true (default) or false: task/data affinity of the broker
#   AGENT_NATIVE        directory of a native agent (polling_agent/ and adapters/ published from ArmoniK.Core) run on
#                       the host instead of the agent image (needs WORKER_IMAGE=native), e.g.
#                       $WORK_SHARED/install/armonik-core/<version>
#   OBJECT              local (default, LocalStorage in $JOBSCRATCH on Lustre) or redis (Redis Cluster in the RAM of
#                       the nodes: REDIS_INSTANCES per node, default 4, of REDIS_MEMORY each, default 12gb; the data
#                       of the whole session must fit, nothing is deleted before its end)
#   BROKER_*            other settings of the broker server, passed to it (e.g. BROKER_PROBE_BUDGET, BROKER_MAX_REORDER_PULLS)
#   CACHE_EVICTION      Pollster__CacheEvictionThreshold of the agents; 0 (default) disables their data cache
#   NODE_CACHE          true: one data cache per node shared by its agents (default: true with the broker)
#   AGENT_SHM_BINDS     false: native agents reach their folders and cache in /dev/shm through the host /dev
#                       instead of binds of their own, so that they are one mount (default true)
#   AGENT_CHUNK         Submitter__PreferredMessageSize of the agents only, in bytes: size of the chunks in which they
#                       write their outputs to the object storage (Core default 2 MiB)
#   AGENT_GC            workstation: the agents use the workstation garbage collector of .NET instead of the server one,
#                       which runs one collection thread per CPU of the node, on the cores of the workers too
#   AGENT_GC_HEAPS      number of heaps (and collection threads) of the server garbage collector of each agent, not bound
#                       to CPUs (default: one per CPU of the node)
#   NUM_COMPUTE_FIRST   agents on the first node (default 20), NUM_COMPUTE_OTHERS on the others (default 80)
#   WORKER_IMAGE, WORKER_CMD   worker of the agents (default HtcMock); WORKER_IMAGE=native runs WORKER_CMD on the
#                              host after sourcing WORKER_ENV

env

export ARMONIK_VERSION=${ARMONIK_VERSION:-0.41.2}
export BROKER_VERSION=${BROKER_VERSION:-$ARMONIK_VERSION}
export AGENT_VERSION=${AGENT_VERSION:-$ARMONIK_VERSION}
export QUEUE=${QUEUE:-activemq}
export OBJECT=${OBJECT:-local}
export BROKER_AFFINITY=${BROKER_AFFINITY:-true}
export CACHE_EVICTION=${CACHE_EVICTION:-0}
export NUM_COMPUTE_FIRST=${NUM_COMPUTE_FIRST:-20}
export NUM_COMPUTE_OTHERS=${NUM_COMPUTE_OTHERS:-80}
export WORKER_CMD=${WORKER_CMD:-/app/ArmoniK.Samples.HtcMock.Server.dll}
export WORKER_ENV=${WORKER_ENV:-/dev/null}
export PROJECT=${PROJECT:-$SLURM_SUBMIT_DIR}
export LOGS_DIR=$WORK_SHARED/armonik/$SLURM_JOB_ID/logs
# MongoDB and ActiveMQ store their data in the RAM of the first node (/dev/shm): compute nodes have no local disk,
# /tmp is a 150 MB tmpfs and Lustre makes every fsync a network round trip. The data is lost at the end of the job.
export DB_DIR=${DB_DIR:-/dev/shm/armonik/db}
export ACTIVEMQ_DATA=${ACTIVEMQ_DATA:-/dev/shm/activemq}
export STORAGE_DIR=$JOBSCRATCH/armonik/storage

export INSTALL_DIR=$WORK_SHARED/install
export PATH=$PATH:$INSTALL_DIR/mongodb-linux-x86_64-rhel93-8.2.2/bin:$INSTALL_DIR/mongosh-2.5.10-linux-x64/bin:$INSTALL_DIR/apache-activemq-6.2.0/bin:$INSTALL_DIR/jdk-21.0.8/bin

cd $PROJECT

case $QUEUE in
    activemq) QUEUE_ENV=singularity/activemq.env; NODE_CACHE=${NODE_CACHE:-false} ;;
    broker)   QUEUE_ENV=singularity/broker.env;   NODE_CACHE=${NODE_CACHE:-true} ;;
    *) echo "Unknown QUEUE=$QUEUE" >&2; exit 1 ;;
esac
export QUEUE_ENV NODE_CACHE
case $OBJECT in
    local) OBJECT_ENV=singularity/object-local.env ;;
    redis) OBJECT_ENV=$LOGS_DIR/object.env ;;
    *) echo "Unknown OBJECT=$OBJECT" >&2; exit 1 ;;
esac
export OBJECT_ENV
REDIS_DIR=/dev/shm/armonik/redis
# per-node data cache in RAM, shared by the agents of the node
NODE_CACHE_DIR=/dev/shm/armonik/cache
# sockets and per-task staging folders of the agents: /tmp is a 150 MB tmpfs, too small for the task data
COMM_DIR=/dev/shm/armonik/comm
CACHE_OPT=""
[ "$NODE_CACHE" = true ] && CACHE_OPT="-k $NODE_CACHE_DIR"

mkdir -p $LOGS_DIR
if [ "$OBJECT" = redis ]; then
    # the cluster clients discover all its instances from the first one
    { cat singularity/object-redis.env; echo "Redis__EndpointUrl=$(getent ahostsv4 $SLURMD_NODENAME | awk 'NR == 1 {print $1}'):7000"; } > $OBJECT_ENV
fi
export EXTRA_ENV=$LOGS_DIR/extra.env
cat > $EXTRA_ENV <<EOF
Broker__Affinity=$BROKER_AFFINITY
Pollster__CacheEvictionThreshold=$CACHE_EVICTION
EOF
# options of the agents only
AGENT_EXTRA_ENV=$LOGS_DIR/agent-extra.env
cp $EXTRA_ENV $AGENT_EXTRA_ENV
[ -n "${AGENT_CHUNK:-}" ] && echo "Submitter__PreferredMessageSize=$AGENT_CHUNK" >> $AGENT_EXTRA_ENV
[ "${AGENT_GC:-}" = workstation ] && echo "DOTNET_gcServer=0" >> $AGENT_EXTRA_ENV
[ -n "${AGENT_GC_HEAPS:-}" ] && printf "DOTNET_GCHeapCount=%x\nDOTNET_GCNoAffinitize=1\n" $AGENT_GC_HEAPS >> $AGENT_EXTRA_ENV

# keep the ActiveMQ log and free the RAM used by the data when the job ends
cleanup() {
    cp $ACTIVEMQ_DATA/activemq.log $LOGS_DIR/ 2>/dev/null
    # stop the agents first, they would keep writing into their cache
    singularity/stop-containers.sh -l $LOGS_DIR 2>/dev/null
    sleep 2
    for dir in $DB_DIR $ACTIVEMQ_DATA $NODE_CACHE_DIR $COMM_DIR $REDIS_DIR; do
        case $dir in /dev/shm/*) rm -rf $dir ;; esac
    done
}
trap cleanup EXIT
trap "exit 143" TERM

module purge
module load singularity
# $SINGULARITY_ALLOWED_DIR is set by the module
export WORKER_IMAGE=${WORKER_IMAGE:-$SINGULARITY_ALLOWED_DIR/armonik_core_htcmock_test_worker_${ARMONIK_VERSION}.sif}
export AGENT_IMAGE=${AGENT_NATIVE:-$SINGULARITY_ALLOWED_DIR/armonik_pollingagent_${AGENT_VERSION}.sif}

set -x

# run on the first node only (SLURM_NODEID == 0)
if [ "$QUEUE" = broker ]; then
    singularity/broker-start.sh -l $LOGS_DIR -i $SINGULARITY_ALLOWED_DIR/armonik_core_broker_${BROKER_VERSION}.sif
else
    singularity/activemq-start.sh -l $LOGS_DIR
fi
singularity/mongodb-start.sh -d $DB_DIR -l $LOGS_DIR

if [ "$OBJECT" = redis ]; then
    REDIS_INSTANCES=${REDIS_INSTANCES:-4}
    # one step on every node; it keeps running (the instances are killed when it ends)
    srun --overlap --cpu-bind=none --nodes=$SLURM_NNODES --ntasks-per-node=1 singularity/redis-start.sh \
        -n $REDIS_INSTANCES -m ${REDIS_MEMORY:-12gb} -d $REDIS_DIR -l $LOGS_DIR &
    redis_nodes=""
    for node in $(scontrol show hostnames "$SLURM_NODELIST"); do
        ip=$(getent ahostsv4 $node | awk 'NR == 1 {print $1}')
        for ((i = 0; i < REDIS_INSTANCES; i++)); do
            until $INSTALL_DIR/redis-7.2.7/prefix/bin/redis-cli -h $ip -p $((7000 + i)) ping >/dev/null 2>&1; do sleep 1; done
            redis_nodes="$redis_nodes $ip:$((7000 + i))"
        done
    done
    $INSTALL_DIR/redis-7.2.7/prefix/bin/redis-cli --cluster create $redis_nodes --cluster-replicas 0 --cluster-yes > $LOGS_DIR/redis-cluster.log 2>&1
    until $INSTALL_DIR/redis-7.2.7/prefix/bin/redis-cli -h $SLURMD_NODENAME -p 7000 cluster info | grep -q cluster_state:ok; do sleep 1; done
fi

sleep 15

singularity/control.sh -n 1 -s $STORAGE_DIR \
    -i $SLURMD_NODENAME \
    -l $LOGS_DIR \
    -q $QUEUE_ENV -x $EXTRA_ENV \
    -c $SINGULARITY_ALLOWED_DIR/armonik_control_${ARMONIK_VERSION}.sif

singularity/compute.sh -n $NUM_COMPUTE_FIRST -s $STORAGE_DIR \
    -c $COMM_DIR \
    -i $SLURMD_NODENAME \
    -l $LOGS_DIR \
    -q $QUEUE_ENV -x $AGENT_EXTRA_ENV $CACHE_OPT \
    -a $AGENT_IMAGE \
    -w $WORKER_IMAGE -m $WORKER_CMD -e $WORKER_ENV

# run on the other nodes only (SLURM_NODEID > 0)
# todo: check things are working properly with multiple nodes
if [ "$SLURM_NNODES" -gt "1" ]; then
    expanded=$(scontrol show hostnames "$SLURM_NODELIST")
    trimmed=$(echo "$expanded" | tail -n +2)
    result=$(echo "$trimmed" | paste -sd, - | xargs scontrol show hostlists)
    echo "$result"

    srun --overlap --nodelist="$result" --nodes=$(($SLURM_NNODES - 1)) --ntasks-per-node=1 --cpus-per-task=$SLURM_NTASKS_PER_NODE singularity/compute.sh \
        -n $NUM_COMPUTE_OTHERS \
        -i $SLURMD_NODENAME \
        -s $STORAGE_DIR \
        -c $COMM_DIR \
        -l $LOGS_DIR \
        -q $QUEUE_ENV -x $AGENT_EXTRA_ENV $CACHE_OPT \
        -a $AGENT_IMAGE \
        -w $WORKER_IMAGE -m $WORKER_CMD -e $WORKER_ENV \
        -W &
fi

# wait for the control plane and all the agents to be started before running the client
until (echo > /dev/tcp/127.0.0.1/1080) 2>/dev/null; do sleep 2; done
# stop the job when an agent is not ready, rather than running the clients for nothing
singularity/wait-ready.sh -n $NUM_COMPUTE_FIRST -i $SLURMD_NODENAME -t ${READY_TIMEOUT:-600} || exit 1
for node in $trimmed; do
    singularity/wait-ready.sh -n $NUM_COMPUTE_OTHERS -i $node -t ${READY_TIMEOUT:-600} || exit 1
done
