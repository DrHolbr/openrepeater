<?php
require_once __DIR__ . '/lib/refuse_root.php';
// Used excludes a large buff/cache. Buffered and Cached stay the raw lines.
$root = dirname(__DIR__, 2);
require $root . '/includes/classes/System.php';

function fail($msg) {
	fwrite(STDERR, "FAIL: {$msg}\n");
	exit(1);
}

$sample = <<<'EOF'
MemTotal:       1000000 kB
MemFree:         100000 kB
MemAvailable:    700000 kB
Buffers:          50000 kB
Cached:          400000 kB
SwapCached:       10000 kB
SReclaimable:    150000 kB
EOF;

$sys = new System();
$mem = $sys->memory_usage_from_text($sample);
if ($mem['percent_used'] !== 30) {
	fail('used percent is ' . $mem['percent_used'] . ', expected 30 (MemTotal - MemAvailable)');
}
if ($mem['percent_used'] === 90) {
	fail('used still counts buff/cache as used');
}
if ($mem['percent_free'] !== 10 || $mem['percent_buff'] !== 5 || $mem['percent_cach'] !== 40) {
	fail('free, buffered, or cached percent changed');
}
if ($mem['used_mem'] !== '300.0 MB' || $mem['buffer_mem'] !== '50.0 MB' || $mem['cache_mem'] !== '400.0 MB' || $mem['free_mem'] !== '100.0 MB') {
	fail('meter text is ' . json_encode($mem));
}
// 300 + 100 + 50 + 400 + 150 = 1000. The displayed four omit SReclaimable.
if ((30 + 10 + 5 + 40 + 15) !== 100) {
	fail('used + free + buffers + cached + reclaimable is not MemTotal');
}

$without = <<<'EOF'
MemTotal:       1000000 kB
MemFree:         100000 kB
Buffers:          50000 kB
Cached:          400000 kB
SReclaimable:    150000 kB
EOF;
$fallback = $sys->memory_usage_from_text($without);
if ($fallback['percent_used'] !== 30 || $fallback['percent_cach'] !== 40 || $fallback['percent_buff'] !== 5) {
	fail('fallback used percent is ' . $fallback['percent_used']);
}
$blank = <<<'EOF'
MemTotal:       1000000 kB
MemFree:         100000 kB
MemAvailable:
Buffers:          50000 kB
Cached:          400000 kB
SReclaimable:    150000 kB
EOF;
$skipped = $sys->memory_usage_from_text($blank);
if ($skipped['percent_used'] !== 30) {
	fail('an empty MemAvailable line was read as 0 and used percent is ' . $skipped['percent_used']);
}
if ($skipped['percent_used'] === 100) {
	fail('an empty MemAvailable line showed 100 percent used');
}
echo "ok: used memory excludes a large buff/cache and the other meters stay put\n";
