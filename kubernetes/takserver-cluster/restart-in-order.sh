#!/usr/bin/env bash
# Restarts the TAK Server cluster in the order it needs after every Ignite
# server has stopped: stop the TAK Server nodes, restart Ignite, then start the
# nodes. Restarting the nodes alone doesn't recover it. Clients reconnect
# once the messaging pods are back.
set -euo pipefail
NS=tak

replicas() { kubectl -n $NS get deploy "$1" -o jsonpath='{.spec.replicas}'; }
messaging=$(replicas messaging); api=$(replicas api); ignite=$(replicas ignite)
[[ $messaging -gt 0 ]] || messaging=2
[[ $api -gt 0 ]] || api=1
[[ $ignite -gt 0 ]] || ignite=2

echo "Stopping the TAK Server nodes"
kubectl -n $NS scale deploy/config deploy/messaging deploy/api --replicas=0 >/dev/null
kubectl -n $NS wait --for=delete pod -l 'app in (config,messaging,api)' --timeout=180s >/dev/null 2>&1 || true

echo "Restarting Ignite"
kubectl -n $NS scale deploy/ignite --replicas=0 >/dev/null
kubectl -n $NS wait --for=delete pod -l app=ignite --timeout=180s >/dev/null 2>&1 || true
kubectl -n $NS scale deploy/ignite --replicas="$ignite" >/dev/null
kubectl -n $NS rollout status deploy/ignite --timeout=300s >/dev/null

echo "Starting the TAK Server nodes"
kubectl -n $NS scale deploy/config --replicas=1 >/dev/null
kubectl -n $NS scale deploy/messaging --replicas="$messaging" >/dev/null
kubectl -n $NS scale deploy/api --replicas="$api" >/dev/null
kubectl -n $NS rollout status deploy/messaging --timeout=600s >/dev/null
kubectl -n $NS rollout status deploy/api --timeout=600s >/dev/null
echo "Done. Clients reconnect on their own."
