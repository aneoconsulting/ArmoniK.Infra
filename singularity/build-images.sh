#!/bin/bash
# Builds the ArmoniK images of a given tag as .sif files and adds them to the container manager.
# Runs on a login node (internet access), from any directory: bash build-images.sh <tag>
#   e.g. bash build-images.sh 0.42.0-featbroker.73.sha.443a90cc
set -u
TAG=${1:?usage: $0 <tag>}
IMAGES="armonik_control armonik_pollingagent armonik_core_broker armonik_core_htcmock_test_worker armonik_core_htcmock_test_client armonik_core_bench_test_worker armonik_core_bench_test_client"

module load singularity
cd $WORK_SHARED/images
for image in $IMAGES; do
    sif=${image}_${TAG}.sif
    # Docker Hub sometimes answers Forbidden while pulling a layer: retry
    for try in 1 2 3 4 5; do
        [ -f $sif ] && break
        singularity build $sif docker://dockerhubaneo/${image}:${TAG} && break
        echo "retry $try for $image"; rm -f $sif; sleep 10
    done
    [ -f $sif ] && idrcontmgr cp $sif || echo "FAILED $image"
done
idrcontmgr ls | grep -F "$TAG"
echo IMAGES DONE
