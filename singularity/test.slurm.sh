#!/bin/bash

#SBATCH --job-name=ArmoniK-test         # nom du job
#SBATCH --nodes=2                       # Nombre total de noeuds
#SBATCH --ntasks-per-node=40            # Nombre de processus MPI par noeud
# /!\ Attention, la ligne suivante est trompeuse mais dans le vocabulaire
# de Slurm "multithread" fait bien référence à l'hyperthreading.
#SBATCH --hint=nomultithread            # 1 processus MPI par coeur physique (pas d'hyperthreading)
#SBATCH --time=00:15:00                 # Temps d’exécution maximum demande (HH:MM:SS)
#SBATCH --output=logs/ArmoniK%j.out          # Nom du fichier de sortie
#SBATCH --error=logs/ArmoniK%j.out           # Nom du fichier d'erreur (ici commun avec la sortie)

# Runs several HtcMock scenarios on a single ArmoniK deployment, then summarizes them.
# Scenarios are given as arguments (default: a-smoke b-compute c-data), each one is singularity/scenarios/<name>.env
# except a-smoke which uses the default singularity/htcmock.env, e.g.:
#   sbatch -A <project>@cpu singularity/test.slurm.sh a-smoke d-bench
#   sbatch -A <project>@cpu --export=ALL,ARMONIK_VERSION=<tag>,QUEUE=broker singularity/test.slurm.sh a-smoke

source singularity/deploy.slurm.sh

set +x

# run_scenario <name> <env_file>: the client exits with 0 when it gets the expected result
run_scenario() {
    local name=$1
    local env_file=$2
    mkdir -p $LOGS_DIR/$name
    timeout 300 singularity/client-htcmock.sh \
        -i $SINGULARITY_ALLOWED_DIR/armonik_core_htcmock_test_client_${ARMONIK_VERSION}.sif \
        -l $LOGS_DIR/$name \
        -f $env_file
    local rc=$?
    if [ $rc -eq 0 ]; then status=PASS; else status="FAIL (rc=$rc)"; fi
    summary="$summary$name: $status$(grep -h -o '"sessionThroughput":[0-9.]*,"nTasks":[0-9]*,"timespan":"[^"]*"' $LOGS_DIR/$name/client.log)\n"
}

# sample the CPU usage of the shared services on the first node
pids=$(echo $(pgrep -u $USER -x mongod) $(pgrep -u $USER -f "java.*activemq" | head -1) $(pgrep -u $USER -f "dotnet .*Submitter.dll") | tr " " ",")
top -b -d 2 -p "$pids" | grep --line-buffered -E "^ *[0-9]+ " | awk '{ print strftime("%T"), $0; fflush() }' > $LOGS_DIR/top-services.log &
top_pid=$!

summary=""
for name in ${@:-a-smoke b-compute c-data}; do
    if [ "$name" = a-smoke ]; then
        run_scenario $name singularity/htcmock.env
    else
        run_scenario $name singularity/scenarios/$name.env
    fi
done
kill $top_pid

echo "===== Scenarios"
printf "$summary"

echo "===== Tasks per session and status"
mongosh --quiet mongodb://127.0.0.1:27017/database --eval '
const names = ["Unspecified", "Creating", "Submitted", "Dispatched", "Completed", "Error", "Timeout", "Cancelling",
               "Cancelled", "Processing", "Processed", "Retried", "Pending", "Paused"];
db.TaskData.aggregate([
  { $group: { _id: { session: "$SessionId", status: "$Status" }, n: { $sum: 1 } } },
  { $sort: { "_id.session": 1, "_id.status": 1 } },
]).forEach(d => print(d._id.session, names[d._id.status] ?? d._id.status, d.n));'

echo "===== Tasks per node"
for dir in $LOGS_DIR/*/; do
    [ -n "$(ls $dir/agent*.log 2>/dev/null)" ] || continue
    echo "$(basename $dir): $(cat $dir/agent*.log | grep -c 'Process task output is')"
done

# Prometheus metrics of the broker and of every agent (data cache hits/misses, affinity)
mkdir -p $LOGS_DIR/metrics
[ "$QUEUE" = broker ] && curl -s http://127.0.0.1:8080/metrics > $LOGS_DIR/metrics/broker.txt
for node in $SLURMD_NODENAME $trimmed; do
    if [ $node = $SLURMD_NODENAME ]; then n=$NUM_COMPUTE_FIRST; else n=$NUM_COMPUTE_OTHERS; fi
    for i in $(seq $n); do
        i=$(printf "%03d" $i)
        curl -s --max-time 5 http://$node:5$i/metrics > $LOGS_DIR/metrics/$node-agent$i.txt
    done
done

echo "===== Agent data cache metrics (sum over the agents of each node)"
for node in $SLURMD_NODENAME $trimmed; do
    cat $LOGS_DIR/metrics/$node-agent*.txt | grep -i -E '^[a-z_]*cache[a-z_]*(\{[^}]*\})? ' |
        awk -v node=$node '{ key = $1; sum[key] += $2 } END { for (k in sum) printf "%s %s %.0f\n", node, k, sum[k] }' | sort
done
if [ "$QUEUE" = broker ]; then
    echo "===== Broker affinity metrics"
    grep -i -E '^[a-z_]*(affinity|mirror)[a-z_]*(\{[^}]*\})? ' $LOGS_DIR/metrics/broker.txt
fi
