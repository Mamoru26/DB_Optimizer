import 'server.dart';

// The same read-only commands can run on a remote server without granting
// the database role OS access. Only the two resulting integers are imported.
const linuxProbe = r'''
mem=$(awk '/^MemTotal:/ {print int($2/1024)}' /proc/meminfo)
cpu=$(nproc)
if [ -r /sys/fs/cgroup/memory.max ]; then
  limit=$(cat /sys/fs/cgroup/memory.max)
  if [ "$limit" != max ] && [ "$((limit/1048576))" -lt "$mem" ]; then
    mem=$((limit/1048576))
  fi
fi
if [ -r /sys/fs/cgroup/cpu.max ]; then
  read -r quota period < /sys/fs/cgroup/cpu.max
  if [ "$quota" != max ] && [ "$((quota/period))" -lt "$cpu" ]; then
    cpu=$((quota/period))
    [ "$cpu" -ge 1 ] || cpu=1
  fi
fi
echo "MEMMB=$mem NCPU=$cpu"''';

const windowsProbe = r'''
$ram = (Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory
"MEMMB=$([math]::Floor($ram / 1MB)) NCPU=$([Environment]::ProcessorCount)"''';

const macProbe =
    r'''echo "MEMMB=$(( $(/usr/sbin/sysctl -n hw.memsize) / 1048576 )) NCPU=$(/usr/sbin/sysctl -n hw.logicalcpu)"''';

Hardware parseHardware(String output) {
  final m = RegExp(r'^MEMMB=(\d+)\s+NCPU=(\d+)$').firstMatch(output.trim());
  final memory = int.tryParse(m?[1] ?? '') ?? 0;
  final cpu = int.tryParse(m?[2] ?? '') ?? 0;
  if (memory < 1024 || memory > 4194304 || cpu < 1 || cpu > 1024) {
    throw const OperationError(
      'Ожидается MEMMB=16384 NCPU=8. Поддерживается 1–4096 ГБ и 1–1024 CPU.',
    );
  }
  return (memoryMiB: memory, cpu: cpu);
}
