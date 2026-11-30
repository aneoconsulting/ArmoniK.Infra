#!/bin/bash

# Starts Redis instances in cluster mode on this node and waits for them (run under srun on every node of the job).
# The data is kept in memory only: no snapshot, no append-only file, no eviction, and the bookkeeping that is not needed
# for it is off (slow log, per command latency tracking, incremental rehashing, synchronous frees).

# Default values
num_instances=4
base_port=7000
max_memory=12gb
data_dir=/dev/shm/armonik/redis
logs_dir="$HOME/armonik/logs"
redis_dir=$WORK_SHARED/install/redis-7.2.7/prefix

usage() {
  echo "Usage: $0 -n <instances> -p <base_port> -m <max_memory> -d <data_directory> -l <logs_directory> [-r <redis_prefix>]"
  echo "  -n Redis instances on the node, listening on the ports base_port, base_port+1, ..."
  echo "  -p Port of the first instance"
  echo "  -m Memory of an instance (Redis maxmemory, e.g. 12gb)"
  echo "  -d Folder of the cluster configuration files"
  echo "  -l Logs directory"
  echo "  -r Prefix of the Redis installation (bin/redis-server)"
  exit 1
}

# Parse short options
while getopts ":n:p:m:d:l:r:" opt; do
  case $opt in
    n) num_instances="$OPTARG" ;;
    p) base_port="$OPTARG" ;;
    m) max_memory="$OPTARG" ;;
    d) data_dir="$OPTARG" ;;
    l) logs_dir="$OPTARG" ;;
    r) redis_dir="$OPTARG" ;;
    \?) echo "Invalid option: -$OPTARG" >&2; usage ;;
    :) echo "Option -$OPTARG requires an argument." >&2; usage ;;
  esac
done

logs_dir="$logs_dir/$(hostname)"
mkdir -p $logs_dir $data_dir

for ((i = 0; i < num_instances; i++)); do
    port=$((base_port + i))
    $redis_dir/bin/redis-server --port $port --bind 0.0.0.0 --protected-mode no \
        --cluster-enabled yes --cluster-config-file $data_dir/nodes-$port.conf --cluster-node-timeout 60000 \
        --save "" --appendonly no --stop-writes-on-bgsave-error no --maxmemory $max_memory --maxmemory-policy noeviction \
        --slowlog-log-slower-than -1 --latency-tracking no --activerehashing no \
        --lazyfree-lazy-server-del yes --lazyfree-lazy-user-del yes --lazyfree-lazy-eviction yes \
        --io-threads 2 --dir $data_dir >> "$logs_dir/redis$port.log" 2>&1 &
done
wait
