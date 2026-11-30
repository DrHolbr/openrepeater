<?php
require_once __DIR__ . '/lib/refuse_root.php';
// Drive functions/svxlink_update.php itself. The written svxlink.conf is the
// assert. Calling the publish functions from this file would miss a deleted
// call at the write site.
$root = dirname(__DIR__, 2);
$tmp = getenv('ORP_TEST_TMPDIR');
if (!is_string($tmp) || $tmp === '') {
	fwrite(STDERR, "FAIL: ORP_TEST_TMPDIR is unset\n");
	exit(1);
}

function fail($msg) {
	fwrite(STDERR, "FAIL: {$msg}\n");
	exit(1);
}

function ini_section($ini, $name) {
	if (!is_string($ini) || preg_match('/\[' . preg_quote($name, '/') . "\\]\n(.*?)(?:\n\\[|\\z)/s", $ini, $match) !== 1) {
		fail('generated config has no [' . $name . '] section');
	}
	return $match[1];
}

function assert_sealed($ini, $rxName, $logicName, $path) {
	$rx = ini_section($ini, $rxName);
	$logic = ini_section($ini, $logicName);
	if (strpos($rx, 'DTMF_DEC_TYPE=NONE') === false || strpos($rx, 'SEL5_DEC_TYPE=NONE') === false || strpos($rx, '1750_MUTING=0') === false || strpos($rx, 'IB_AFSK_ENABLE=0') === false || strpos($rx, 'OB_AFSK_ENABLE=0') === false || strpos($rx, 'SQL_DET=VOX') === false || strpos($rx, 'VOX_THRESH=32767') === false) {
		fail($path . ' left the RX section unsealed: ' . $rx);
	}
	if (strpos($rx, 'DTMF_SERIAL') !== false || strpos($rx, 'CTCSS_FQ') !== false) {
		fail($path . ' left DTMF_SERIAL or CTCSS_FQ in the RX section');
	}
	foreach (array('OPEN_ON_1750', 'OPEN_ON_SEL5', 'OPEN_ON_CTCSS', 'OPEN_ON_DTMF', 'CLOSE_ON_SEL5', 'SEL5_MACRO_RANGE', 'CTCSS_TO_TG') as $banned) {
		if (strpos($logic, $banned) !== false || strpos($rx, $banned) !== false) {
			fail($path . ' still contains ' . $banned);
		}
	}
}

if (isset($argv[1]) && $argv[1] === 'run') {
	$save = getenv('ORP_SESSION_PATH');
	if (!is_string($save) || $save === '') {
		fail('session path unset');
	}
	ini_set('session.save_path', $save);
	session_start();
	$_SESSION['username'] = 'admin';
	$_SESSION['userID'] = 1;
	$_SESSION['csrf_token'] = '0123456789abcdef0123456789abcdef';
	$_POST['csrf_token'] = $_SESSION['csrf_token'];
	$_POST['return_url'] = 'dashboard.php';
	$_SERVER['REQUEST_METHOD'] = 'POST';
	$_SERVER['HTTP_HOST'] = '127.0.0.1';
	$_SERVER['SERVER_NAME'] = '127.0.0.1';
	$_SERVER['SERVER_PORT'] = '80';
	$_SERVER['DOCUMENT_ROOT'] = $root;
	ob_start();
	require $root . '/functions/svxlink_update.php';
	ob_end_clean();
	exit(0);
}

$modes = array(
	'repeater' => 'ORP_RepeaterLogic_Port1',
	'simplex' => 'ORP_SimplexLogic_Port1',
);
foreach ($modes as $mode => $logic) {
	$work = $tmp . '/seal-write-' . $mode . '-' . getmypid();
	$orpRoot = $work . '/root';
	$asound = $work . '/asound';
	$sess = $work . '/sessions';
	$db = $work . '/openrepeater.db';
	if (!mkdir($orpRoot . '/usr/share/svxlink/events.d', 0755, true) || !mkdir($asound, 0755, true) || !mkdir($sess, 0755, true)) {
		fail('fixture dirs');
	}
	file_put_contents($orpRoot . '/usr/share/svxlink/events.d/RepeaterLogic.tcl', "namespace eval RepeaterLogic {\n}\n");
	file_put_contents($orpRoot . '/usr/share/svxlink/events.d/SimplexLogic.tcl', "namespace eval SimplexLogic {\n}\n");
	file_put_contents($asound . '/cards', " 0 [Headphones     ]: test - test\n");
	file_put_contents($asound . '/pcm', '');
	if (!copy($root . '/install/sql/openrepeater.db', $db) || !chmod($db, 0600)) {
		fail('db copy');
	}
	$sql = new SQLite3($db);
	$sql->exec("UPDATE settings SET value = '{$mode}' WHERE keyID = 'orp_Mode'");
	$sql->exec("UPDATE settings SET value = 'W1AW' WHERE keyID = 'callSign'");
	$sql->exec("UPDATE settings SET value = '20' WHERE keyID = 'ID_Morse_WPM'");
	$sql->exec("UPDATE settings SET value = 'disabled' WHERE keyID = 'ID_Long_Mode'");
	$sql->exec("UPDATE ports SET rxMode = 'cos', rxGPIO = NULL, txGPIO = NULL, rxAudioDev = 'alsa:plughw:0|0', txAudioDev = 'alsa:plughw:0|0' WHERE portNum = 1");
	$sql->exec("UPDATE modules SET moduleEnabled = 0");
	$sql->close();
	putenv('ORP_BENCH_TEST_HARNESS=1');
	putenv('ORP_SEAL_PROBE=1');
	putenv('ORP_DB_PATH=' . $db);
	putenv('ORP_ROOT=' . $orpRoot);
	putenv('ORP_FLAG_STORE=sqlite');
	putenv('ORP_PROC_ASOUND=' . $asound);
	putenv('ORP_SESSION_PATH=' . $sess);
	putenv('ORP_WEB_ROOT=' . $root);
	$cmd = escapeshellarg(PHP_BINARY) . ' ' . escapeshellarg(__FILE__) . ' run';
	passthru($cmd, $rc);
	$confPath = $orpRoot . '/etc/svxlink/svxlink.conf';
	$conf = is_file($confPath) ? file_get_contents($confPath) : false;
	if (!is_string($conf) || $conf === '') {
		fail($mode . ' svxlink_update.php did not write svxlink.conf (rc ' . $rc . ')');
	}
	assert_sealed($conf, 'RX_Port1', $logic, $mode . ' svxlink_update.php write');
	echo "ok: {$mode} svxlink_update.php write seals the generated config\n";
}
