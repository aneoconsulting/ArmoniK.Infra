#!/bin/bash

# Default values
broker_image="docker://dockerhubaneo/armonik_core_broker:0.42.0-featbroker.73.sha.443a90cc"
logs_dir="$HOME/armonik/logs"

usage() {
  echo "Usage: $0 -i <broker_image> -l <logs_directory>"
  echo "  -i Broker image"
  echo "  -l Logs directory"
  exit 1
}

# Parse short options
while getopts ":i:l:" opt; do
  case $opt in
    i) broker_image="$OPTARG" ;;
    l) logs_dir="$OPTARG" ;;
    \?) echo "Invalid option: -$OPTARG" >&2; usage ;;
    :) echo "Option -$OPTARG requires an argument." >&2; usage ;;
  esac
done

mkdir -p $logs_dir

# in-memory queue: its content is lost when it stops. The settings of the broker in the environment (BROKER_*, e.g.
# BROKER_PROBE_BUDGET, BROKER_MAX_REORDER_PULLS) are passed to it; the broker ignores the other BROKER_ variables.
nohup singularity run \
    --env-file <(env | grep ^BROKER_ | grep -v ^BROKER_LISTEN=) \
    --env BROKER_LISTEN=0.0.0.0:8080 \
    -C -e \
    --no-home \
    --no-init \
    $broker_image >> "$logs_dir/broker.log" 2>&1 &
echo $! > "$logs_dir/broker.pid"

until curl -sf -o /dev/null http://127.0.0.1:8080/v1/health; do
    sleep 1
done
echo "Broker ready"
