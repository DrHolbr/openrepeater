<?php
require_once __DIR__ . '/lib/refuse_root.php';
// 2.1.3 backups still restore. version_info is not one of the backup tables.
$root = $argv[1];
$work = $argv[2];
require $root . '/includes/classes/PathGuard.php';
require $root . '/includes/classes/Database.php';
require $root . '/includes/classes/Modules.php';
require $root . '/includes/classes/BackupRestore.php';

function fail($msg) {
	fwrite(STDERR, "FAIL: {$msg}\n");
	exit(1);
}

if (!is_dir($work) && !mkdir($work, 0755, true)) {
	fail('work dir');
}
$liveDb = $work . '/live.db';
$oldDb = $work . '/old213.db';
if (!copy($root . '/install/sql/openrepeater.db', $liveDb) || !copy($liveDb, $oldDb) || !chmod($liveDb, 0600) || !chmod($oldDb, 0600)) {
	fail('could not copy the seed database');
}
$live = new SQLite3($liveDb);
$live->exec("UPDATE version_info SET version_num='2.2.0'");
$live->exec("UPDATE settings SET value='live-station' WHERE keyID='callSign'");
$usersBefore = $live->querySingle('SELECT COUNT(*) FROM users');
$live->close();
$old = new SQLite3($oldDb);
$old->exec("UPDATE settings SET value='from-213' WHERE keyID='callSign'");
$old->close();

$backup = $work . '/backup';
$sounds = $work . '/sounds';
$modules = $work . '/modules';
foreach (array($backup, $sounds, $modules, $modules . '/Help') as $dir) {
	if (!mkdir($dir, 0755, true) && !is_dir($dir)) {
		fail('mkdir ' . $dir);
	}
}
putenv('ORP_DB_PATH=' . $oldDb);
putenv('ORP_FLAG_STORE=sqlite');
$_SERVER['DOCUMENT_ROOT'] = $root;
$_SERVER['HTTP_HOST'] = '127.0.0.1';
$_SERVER['HTTPS'] = '';
$sql = $work . '/backup.sql';
$exporter = new Database();
if ($exporter->db_export(array('settings', 'gpio_pins', 'ports', 'modules'), $sql) !== true) {
	fail('could not export a 2.1.3-shaped backup');
}
$ini = $work . '/backup.ini';
file_put_contents($ini, "[ORP_Backup]\norp_version = \"2.1.3\"\norp_callsign = \"FROM213\"\nbackup_date = \"2020/01/01 00:00:00\"\n");
$pack = $work . '/pack';
if (!mkdir($pack, 0755, true)) {
	fail('pack dir');
}
foreach (array('backup.sql' => $sql, 'backup.ini' => $ini) as $name => $src) {
	if (!copy($src, $pack . '/' . $name)) {
		fail('pack copy');
	}
}
$orp = $backup . '/from213.orp';
$phar = new PharData($work . '/from213.tar');
$phar->buildFromDirectory($pack);
$phar->compress(Phar::GZ);
unset($phar);
if (!rename($work . '/from213.tar.gz', $orp)) {
	fail('could not name the orp archive');
}
@unlink($work . '/from213.tar');

putenv('ORP_DB_PATH=' . $liveDb);
putenv('ORP_BACKUP_PATH=' . $backup);
putenv('ORP_SOUNDS_PATH=' . $sounds);
putenv('ORP_MODULES_PATH=' . $modules);
$restore = new BackupRestore();
ob_start();
$restore->pre_restore_validation('from213.orp');
$json = ob_get_clean();
$data = json_decode($json, true);
if (!is_array($data) || ($data['status'] ?? '') !== 'ok' || ($data['versionMatch'] ?? true) !== false || ($data['backup_orp_verion'] ?? '') !== '2.1.3') {
	fail('2.1.3 backup was not accepted: ' . $json);
}
$result = $restore->restore_backup();
if (!is_array($result) || ($result['msgType'] ?? '') !== 'success') {
	fail('2.1.3 backup did not restore: ' . json_encode($result));
}
$check = new SQLite3($liveDb);
$call = $check->querySingle("SELECT value FROM settings WHERE keyID='callSign'");
$version = $check->querySingle('SELECT version_num FROM version_info');
$usersAfter = $check->querySingle('SELECT COUNT(*) FROM users');
if ($call !== 'from-213' || $version !== '2.2.0' || $usersAfter !== $usersBefore) {
	fail('restore changed version or users, or missed the call sign: ' . $call . ' ' . $version);
}
echo "ok: a 2.1.3 backup restores and the station version stays 2.2.0\n";
