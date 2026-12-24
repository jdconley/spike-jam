#!/bin/bash
# Debug only: the whole suite without a debugger, watched for crashes and freezes. Usage: dbg.sh <simulator>
T=$RUNNER_TEMP; O=$T/out; mkdir -p "$O"; L=$O/tests.log; : > "$L"
app() { pgrep -f 'SpikeJam.app/SpikeJam' | head -1; }
(while sleep 10; do date +%s; done) > "$O/heartbeat.log" &
(while sleep 20; do p=$(app); [ -n "$p" ] && echo "$(date +%T) $(ps -o rss=,%cpu=,state= -p "$p") | $(sysctl -n vm.loadavg) | pressure $(sysctl -n kern.memorystatus_vm_pressure_level)"; done) > "$O/mem.log" 2>&1 &
# When the tests have printed nothing for 100 s, look at the app and at everything else.
(n=0; while sleep 10; do
  quiet=$(( $(date +%s) - $(stat -f %m "$L") )); p=$(app)
  if [ "$quiet" -gt 100 ] && [ -n "$p" ] && [ $n -lt 6 ]; then
    n=$((n + 1)); echo "$(date +%T) quiet $quiet s, look $n; last: $(tail -c 300 "$L" | tr '\n' ' ')" >> "$O/quiet.log"
    sample "$p" 3 -mayDie -file "$O/sample-$n.txt" > /dev/null 2>&1 &
    sudo -n spindump -notarget 3 10 -file "$O/spindump-$n.txt" > /dev/null 2>&1 &
    top -l 2 -n 15 -o cpu -stats pid,command,cpu,mem,state > "$O/top-$n.txt" 2>&1 &
    sleep 90
  fi
done) &
echo "start $(date)"; python3 scripts/nodebugger.py
xcodebuild test -project SpikeJam.xcodeproj -scheme SpikeJam -destination "platform=iOS Simulator,id=$1" -only-testing:SpikeJamTests/ControllerInputTests -test-iterations 40 -resultBundlePath "$T/t.xcresult" > "$L" 2>&1; echo "xcodebuild exit $? $(date)"
sleep 20
echo "##### quiet"; cat "$O/quiet.log" 2>/dev/null
echo "##### heartbeat gaps"; awk 'p && $1-p > 25 {print p, $1-p} {p=$1}' "$O/heartbeat.log"
echo "##### failures"; scripts/test-failures.sh "$T/t.xcresult" | cut -c1-1500
echo "##### suites"; LC_ALL=C grep -aE "Suite .*(passed|failed) after|Test run with|recorded an issue|Restarting" "$L" | cut -c1-500
for f in ~/Library/Logs/DiagnosticReports/SpikeJam*.ips; do [ -e "$f" ] && cp "$f" "$O/" && echo "##### $f"; done
cp ~/Library/Logs/DiagnosticReports/searchd*.ips "$O/" 2>/dev/null
log show --last 90m --style compact --predicate 'process == "SpikeJam" AND messageType >= 16' 2>/dev/null | tail -20000 > "$O/app-errors.log"
log show --last 90m --style compact --predicate 'process == "kernel" AND eventMessage CONTAINS[c] "SpikeJam"' 2>/dev/null | tail -300 > "$O/kernel.log"
ls -la "$O"; exit 0
