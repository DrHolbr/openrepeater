<?php
require_once __DIR__ . '/lib/refuse_root.php';
// Trixie's pico2wave exits 1 unless -w names the output. The argv is the test.
$tmp = getenv('ORP_TEST_TMPDIR');
if (!is_string($tmp) || $tmp === '') {
	fwrite(STDERR, "FAIL: ORP_TEST_TMPDIR is unset\n");
	exit(1);
}
$work = $tmp . '/pico-argv-' . getmypid();
if (!mkdir($work . '/bin', 0755, true)) {
	fwrite(STDERR, "FAIL: work dir\n");
	exit(1);
}
$argvLog = $work . '/argv';
$stub = $work . '/bin/pico2wave';
file_put_contents($stub, "#!/bin/bash\nprintf '%s\\n' \"\$@\" > " . escapeshellarg($argvLog) . "\nprev=\nout=\nfor arg in \"\$@\"; do\n\tif [ \"\$prev\" = -w ]; then out=\$arg; fi\n\tprev=\$arg\ndone\nif [ -z \"\$out\" ]; then exit 1; fi\nprintf 'R' > \"\$out\"\nexit 0\n");
chmod($stub, 0755);
putenv('PATH=' . $work . '/bin:' . getenv('PATH'));
require dirname(__DIR__, 2) . '/includes/classes/TTS.php';

function fail($msg) {
	fwrite(STDERR, "FAIL: {$msg}\n");
	exit(1);
}

function run_pico($wav, $settings, $text) {
	$method = new ReflectionMethod('TTS', 'synth_pic02wave');
	$method->setAccessible(true);
	return $method->invoke(null, $text, $wav, $settings);
}

$wav = $work . '/out.wav';
if (run_pico($wav, array('tts_pic02wave_voice' => 'default'), 'hello repeater') !== true) {
	fail('default voice did not synthesize');
}
$lines = file($argvLog, FILE_IGNORE_NEW_LINES);
if ($lines !== array('-l', 'en-US', '-w', $wav, '--', 'hello repeater')) {
	fail('default voice argv was ' . json_encode($lines));
}
if (file_get_contents($wav) !== 'R') {
	fail('pico2wave was not given a -w file');
}

$wavGb = $work . '/gb.wav';
if (run_pico($wavGb, array('tts_pic02wave_voice' => 'en-GB'), '--wave=not-an-option') !== true) {
	fail('en-GB did not synthesize');
}
$lines = file($argvLog, FILE_IGNORE_NEW_LINES);
if ($lines !== array('-l', 'en-GB', '-w', $wavGb, '--', '--wave=not-an-option')) {
	fail('en-GB argv was ' . json_encode($lines));
}
echo "ok: pico2wave is called with -l, -w, --, and the text\n";
