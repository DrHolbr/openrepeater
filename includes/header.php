<?php
################################################################################
# AUTOLOAD CLASSES
require_once(rtrim($_SERVER['DOCUMENT_ROOT'], '/') . '/includes/autoloadClasses.php');
################################################################################

$Database = new Database();
$settings = $Database->get_settings();
?>


<!DOCTYPE html>
<html lang="en">
<head>
	<meta charset="utf-8">
	<?php
	if (session_status() === PHP_SESSION_ACTIVE) {
		require_once(__DIR__ . '/classes/RequestGuard.php');
		echo '<meta name="csrf-token" content="' . htmlspecialchars(RequestGuard::ensureToken(), ENT_QUOTES, 'UTF-8') . '">' . "\n";
	}
	?>
	<title>OpenRepeater<?php if (isset($pageTitle)) { echo " | ".$pageTitle; } ?></title>
	<meta name="viewport" content="width=device-width, initial-scale=1.0">

	<!-- The styles -->
	<link id="bs-css" href="../theme/css/bootstrap-classic.css" rel="stylesheet">
	<style type="text/css">
	  body {
		padding-bottom: 40px;
	  }
	  .sidebar-nav {
		padding: 9px 0;
	  }
	</style>

	<link href='../theme/css/bootstrap-responsive.css' rel='stylesheet'>
	<link href='../theme/css/openrepeater.css' rel='stylesheet'>
	<link href='../theme/css/jquery-ui-1.8.21.custom.css' rel='stylesheet'>
	<link href='../theme/css/fullcalendar.css' rel='stylesheet'>
	<link href='../theme/css/fullcalendar.print.css' rel='stylesheet'  media='print'>
	<link href='../theme/css/chosen.css' rel='stylesheet'>
	<link href='../theme/css/uniform.default.css' rel='stylesheet'>
	<link href='../theme/css/colorbox.css' rel='stylesheet'>
	<link href='../theme/css/jquery.cleditor.css' rel='stylesheet'>
	<link href='../theme/css/jquery.noty.css' rel='stylesheet'>
	<link href='../theme/css/noty_theme_default.css' rel='stylesheet'>
	<link href='../theme/css/elfinder.min.css' rel='stylesheet'>
	<link href='../theme/css/elfinder.theme.css' rel='stylesheet'>
	<link href='../theme/css/jquery.iphone.toggle.css' rel='stylesheet'>
	<link href='../theme/css/opa-icons.css' rel='stylesheet'>
	<link href='../theme/css/uploadify.css' rel='stylesheet'>
	
	<?php 
	// Display custom CSS if defined by page
	if (isset($customCSS)) {
		echo "<!-- custom CSS for current page -->\n";
		$customCSS = preg_replace('/\s+/', '', $customCSS);
		$cssArray = explode(',',$customCSS);
		foreach ($cssArray as $cssfile) {
		  echo "\t<link href='../theme/css/".$cssfile."' rel='stylesheet'>\n";
		}
	}

	// Display module admin CSS if defined
	if (isset($moduleCSS)) {
		echo "<!-- custom CSS for module admin page -->\n";
		echo "\t<link href='".$moduleCSS."' rel='stylesheet'>\n";
	}
	?>


	<!-- The HTML5 shim, for IE6-8 support of HTML5 elements -->
	<!--[if lt IE 9]>
	  <script src="http://html5shim.googlecode.com/svn/trunk/html5"></script>
	<![endif]-->

	<!-- The fav icon -->
	<link rel="shortcut icon" href="../theme/img/favicon.ico">

	<?php if (isset($header_scripts)) { echo $header_scripts; } ?>

</head>

<body<?php if (isset($body_onload)) { echo ' ' . $body_onload; } ?>>
	<?php if(!isset($no_visible_elements) || !$no_visible_elements)	{ ?>

	<!-- Server Notifications -->

<?php
	$pageName = 'dashboard.php';
	if (isset($_SERVER['SCRIPT_NAME']) && is_string($_SERVER['SCRIPT_NAME'])) {
		$baseName = basename($_SERVER['SCRIPT_NAME']);
		if (preg_match('/^[A-Za-z0-9][A-Za-z0-9._-]*\.php$/', $baseName)) {
			$pageName = $baseName;
		}
	}
	$current_page_url = '../' . $pageName;

	/* CHECK FOR UPDATE FLAG AND NOTIFY USER IF SERVER NEEDS RESTARTED */
	$updateFlage = $Database->get_update_flag();
?>

<?php if (isset($_GET['ident_clip']) && preg_match('/^[A-Za-z0-9._()-]+\.wav$/', $_GET['ident_clip'])) { ?>
	<div class="alert alert-error">Identification clip <?php echo htmlspecialchars($_GET['ident_clip'], ENT_QUOTES, 'UTF-8'); ?> is missing from the identification library. The configuration was not written. svxlink was not restarted.</div>
<?php } elseif (isset($_GET['module_id']) && preg_match('/^[0-9]{1,4}$/', $_GET['module_id'])) { ?>
	<div class="alert alert-error">Module ID <?php echo htmlspecialchars($_GET['module_id'], ENT_QUOTES, 'UTF-8'); ?> is used by more than one module. The configuration was not written. svxlink was not restarted.</div>
<?php } elseif (isset($_GET['module_missing']) && preg_match('/^[A-Za-z][A-Za-z0-9_]{0,31}$/', $_GET['module_missing'])) { ?>
	<div class="alert alert-error">module files for <?php echo htmlspecialchars($_GET['module_missing'], ENT_QUOTES, 'UTF-8'); ?> are missing; re-upload the module. The configuration was not written. svxlink was not restarted.</div>
<?php } elseif (isset($_GET['publish_failed'])) { ?>
	<div class="alert alert-error">The repeater configuration was not written. svxlink was not restarted.</div>
<?php } elseif (isset($_GET['gpio_expander_missing'])) {
	$gpioPin = (isset($_GET['gpio_pin']) && preg_match('/^[0-9]{1,4}$/', $_GET['gpio_pin'])) ? $_GET['gpio_pin'] : '?';
	$gpioExpander = (isset($_GET['gpio_expander']) && $_GET['gpio_expander'] === 'MCP23017') ? 'MCP23017' : 'MCP23017';
?>
	<div class="alert alert-error">GPIO pin <?php echo htmlspecialchars($gpioPin, ENT_QUOTES, 'UTF-8'); ?> needs the <?php echo $gpioExpander; ?> expander, and that chip is not attached. svxlink was not restarted.</div>
<?php } elseif (isset($_GET['gpio_setup_failed'])) { ?>
	<div class="alert alert-error">GPIO setup was refused. svxlink was not restarted.</div>
<?php } ?>
<?php if (isset($_GET['gpio_degraded'])) { ?>
	<div class="alert alert-error">Built in degraded mode. Pi-Repeater board (MCP23017) not found. Reattach the board and rebuild.</div>
<?php } ?>
<?php if (isset($_GET['audio_degraded'])) { ?>
	<div class="alert alert-error">Built in audio-degraded mode. A configured capture or playback device was not found. Attach the sound card and rebuild.</div>
<?php } ?>
<?php echo GpioMap::degradedBannerHtml(); ?>
<?php echo AudioMap::degradedBannerHtml(); ?>
<?php if (isset($settings['orp_Mode']) && $settings['orp_Mode'] === 'advanced') { ?>
	<div class="alert">Advanced mode writes svxlink.conf as entered. A missing Pi-Repeater board or a missing sound card does not get the degraded fallback.</div>
<?php } ?>

	<div class="server_bar_wrap"<?php if ($updateFlage == false) { echo ' style="display: none;"'; } ?>>
	<div class="server_bar">
		<span>Repeater Configuration Files Rebuild & Restart Required: </span>
		<button class="rebuild_button" data-toggle="modal" data-target="#restartServer"><i class="icon-refresh icon-white"></i> Rebuild & Restart Repeater</button>
	</div>
	<div class="server_bar_spacer"></div>
	</div>


	<!-- Modal - RESTART SERVER -->
	<div class="modal fade" id="restartServer" tabindex="-1" role="dialog" aria-labelledby="myModalLabel" aria-hidden="true">
	  <div class="modal-dialog">
	    <div class="modal-content">
	      <div class="modal-header">
		<h3 class="modal-title" id="myModalLabel">Rebuild & Restart Repeater</h3>
	      </div>
	      <div class="modal-body">
			<h4>Are You Sure You Want to Do This?</h4>
			<p>This will generate new configuration files based on the setting you have updated here. After the files have been created the repeater software will have to be restarted. You should check to make sure that the repeater is currently at idle and that there are no active conversations taking place. Any active Echolink connections will be disconnected. Do you still wish to proceed?</p>
	      </div>
	      <div class="modal-footer">
			<form action="functions/svxlink_update.php" method="post" style="margin:0;">
				<input type="hidden" name="return_url" value="<?php echo $current_page_url; ?>">
				<button type="button" class="btn btn-default" data-dismiss="modal">Cancel</button>
				<button type="submit" class="btn btn-success"><i class="icon-refresh icon-white"></i> Restart</button>
			</form>
	      </div>
	    </div><!-- /.modal-content -->
	  </div><!-- /.modal-dialog -->
	</div>
	<!-- /.modal -->




	<!-- topbar starts -->
	<div class="navbar">
		<div class="navbar-inner">
			<div class="container-fluid">
				<a class="btn btn-navbar" data-toggle="collapse" data-target=".top-nav.nav-collapse,.sidebar-nav.nav-collapse">
					<span class="icon-bar"></span>
					<span class="icon-bar"></span>
					<span class="icon-bar"></span>
				</a>

				<div class="header-logo">
					<a href="../dashboard.php"><img src="../theme/img/OpenRepeaterLogo-Header.png"></a>
				</div>

				<!-- user dropdown starts -->
				<div class="btn-group pull-right" >
					<a class="btn dropdown-toggle" data-toggle="dropdown" href="#">
						<i class="icon-user"></i><span class="hidden-phone"> <?php echo $_SESSION['username'];?></span>
						<span class="caret"></span>
					</a>
					<ul class="dropdown-menu">
						<li><a href="../login.php?action=setPassword">Change Password</a></li>
						<li class="divider"></li>
						<li><a href="../backup.php">Backup & Restore</a></li>
						<li class="divider"></li>
						<li><a href="../login.php?action=logout">Logout</a></li>
					</ul>
				</div>
				<!-- user dropdown ends -->
			</div>
		</div>
	</div>
	<!-- topbar ends -->
	<?php } ?>
	<div class="container-fluid">
		<div class="row-fluid">
		<?php if(!isset($no_visible_elements) || !$no_visible_elements) { ?>

			<!-- left menu starts -->
			<div class="span2 main-menu-span">
				<div class="well nav-collapse sidebar-nav">
					<ul class="nav nav-tabs nav-stacked main-menu">
						<li class="nav-header hidden-tablet">Main</li>
						<?php
						switch ($settings['orp_Mode']) {
						    case "advanced":
						    	?>
									<li><a class="ajax-link" href="dashboard.php"><i class="icon-home"></i><span class="hidden-tablet"> Dashboard</span></a></li>
									<li><a class="ajax-link" href="advanced.php"><i class="icon-wrench"></i><span class="hidden-tablet"> Advanced</span></a></li>
									<li><a class="ajax-link" href="gpio.php"><i class="icon-info-sign"></i><span class="hidden-tablet"> GPIO Map</span></a></li>
									<li><a class="ajax-link" href="log.php"><i class="icon-list-alt"></i><span class="hidden-tablet"> Repeater Log</span></a></li>
								<?php
						        break;


						    default:
						    	?>
									<li><a class="ajax-link" href="dashboard.php"><i class="icon-home"></i><span class="hidden-tablet"> Dashboard</span></a></li>
									<li><a class="ajax-link" href="settings.php"><i class="icon-wrench"></i><span class="hidden-tablet"> General Settings</span></a></li>
									<li><a class="ajax-link" href="identification.php"><i class="icon-bullhorn"></i><span class="hidden-tablet"> Identification</span></a></li>
									<li><a class="ajax-link" href="courtesy_tone.php"><i class="icon-music"></i><span class="hidden-tablet"> Courtesy Tones</span></a></li>
									<?php
										$ModulesClass = new Modules();
										echo $ModulesClass->nav_setting_links();
									?>	
									<li><a class="ajax-link" href="ports.php"><i class="icon-cog"></i><span class="hidden-tablet"> Interface</span></a></li>
									<li><a class="ajax-link" href="gpio.php"><i class="icon-info-sign"></i><span class="hidden-tablet"> GPIO Map</span></a></li>
									<li><a class="ajax-link" href="log.php"><i class="icon-list-alt"></i><span class="hidden-tablet"> Repeater Log</span></a></li>
									<li><a class="ajax-link" href="dtmf.php"><i class="icon-th"></i><span class="hidden-tablet"> DTMF Reference</span></a></li>
								<?php
						}
						?>
					</ul>
				</div><!--/.well -->
			</div><!--/span-->
			<!-- left menu ends -->

			<noscript>
				<div class="alert alert-block span10">
					<h4 class="alert-heading">Warning!</h4>
					<p>You need to have <a href="http://en.wikipedia.org/wiki/JavaScript" target="_blank">JavaScript</a> enabled to use this site.</p>
				</div>
			</noscript>

			<div id="content" class="span10">
			<!-- content starts -->
			<?php } ?>
