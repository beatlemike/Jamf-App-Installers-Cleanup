#!/bin/zsh --no-rcs

####################################################################################################
#
# Jamf App Installers Cleanup
#
####################################################################################################
#
# Description
#
#   Cleans up the local Jamf App Installers cache and LaunchDaemons for one or all staged apps,
#   then optionally flushes failed/pending MDM commands and sends a Blank Push via the Jamf Pro API
#
####################################################################################################
#
# HISTORY
#
#   Version 1.0.0, 12.17.2026, Mike Fredette (@beatlemike)
#
####################################################################################################

####################################################################################################
#
# Global Variables
#
####################################################################################################

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Jamf Parameters
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

jamf_url="$4"                   # Parameter 4 (eg: https://yourcompany.jamfcloud.com, auto-detected if blank)
client_id="$5"                  # Parameter 5 (eg: API Client ID)
client_secret="$6"              # Parameter 6 (eg: API Client Secret)
log_folder="${7:-"YourOrg"}"    # Parameter 7 (eg: ORG, the subfolder inside Logs)
target_app="$8"                 # Parameter 8 (eg: Zoom, or ALL for every app; blank shows the dialogs)

# No URL given? Ask the Mac where it phones home
[[ -z "$jamf_url" ]] && jamf_url=$(/usr/bin/defaults read /Library/Preferences/com.jamfsoftware.jamf.plist jss_url 2>/dev/null)

# Trim the trailing slash
jamf_url="${jamf_url%/}"

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Paths
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

dialog_bin="/usr/local/bin/dialog"
app_installers_dir="/Library/Application Support/JamfAppInstallers"
launch_daemons_dir="/Library/LaunchDaemons"

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# User
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Get the logged in user and their home folder
logged_in_user=$(/usr/bin/stat -f %Su /dev/console)
user_home=$(/usr/bin/dscl . -read "/Users/$logged_in_user" NFSHomeDirectory | /usr/bin/awk '{print $2}')

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Logging
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Use the user's Logs folder if someone's logged in, otherwise the system Logs folder
if [[ -z "$logged_in_user" || "$logged_in_user" == "root" || "$logged_in_user" == "loginwindow" ]]; then
	log_dir="/Library/Logs/$log_folder"
else
	log_dir="$user_home/Library/Logs/$log_folder"
fi
log_name="Jamf App Installers Cleanup $(/bin/date "+%Y-%m-%d %H.%M.%S").log"
logfile="$log_dir/$log_name"

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Computer Info
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Grab the hardware info once and pick out what we need
hw_blob=$(/usr/sbin/system_profiler -json SPHardwareDataType)
serial=$(echo "$hw_blob" | /usr/bin/jq -r '.SPHardwareDataType[0].serial_number')
model=$(echo "$hw_blob" | /usr/bin/jq -r '.SPHardwareDataType[0].machine_name')
macos_ver=$(/usr/bin/sw_vers -productVersion)

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Dialog
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

banner_color="#000080"          # Set to your org's color
all_apps_label="ALL APPS (Nuclear Option)"

# Find the Self Service+ icon for the overlay
ss_icon=$(/usr/bin/mdfind "kMDItemCFBundleIdentifier == 'com.jamf.selfserviceplus'" | /usr/bin/head -1)
ss_icon="$ss_icon/Contents/Resources/AppIcon.icns"

# The house style, shared by every window
dialog_style=(
	--bannerimage "colour=$banner_color"
	--bannertitle "Jamf App Installers Cleanup"
	--icon "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/TrashIcon.icns"
	--buttonstyle center
)

####################################################################################################
#
# Functions
#
####################################################################################################

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Logging
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Logs a timestamped message to terminal
logMe() {
	local msg="$1"
	local notimestamp="$2"

	if [[ -z "$msg" || -n "$notimestamp" ]]; then
		echo "$msg"
		[[ -n "$logfile" ]] && echo "$msg" >> "$logfile"
		return
	fi

	local ts
	ts=$(date "+%b %e %T")

	echo "$ts $msg"
	[[ -n "$logfile" ]] && echo "$ts $msg" >> "$logfile"
}

# Logs a success message
logSuccess() {
	logMe "✅ $1"
}

# Logs a warning message
logWarn() {
	logMe "⚠️ $1"
}

# Logs an error message
logError() {
	logMe "❌ $1"
}

# Logs the closing banner and exits with the given code
exitScript() {
	logMe ""
	logMe "================================================================" "banner"
	if [[ "$1" -eq 0 ]]; then
		logMe " ✅ Jamf App Installers Cleanup Complete" "banner"
	else
		logMe " ❌ Jamf App Installers Cleanup Failed ($1)" "banner"
	fi
	logMe "================================================================" "banner"

	exit "$1"
}

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# swiftDialog
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Shows the app picker and MDM options, then saves what was picked
showCleanupPicker() {
	local dialog_output

	local dropdown=()

	# Only show the dropdown if there's something to put in it
	if [[ -n "$dropdown_list" ]]; then
		dropdown=(--selecttitle "Target Application" --selectvalues "$dropdown_list")
	fi

	dialog_output=$("$dialog_bin" "${dialog_style[@]}" \
		--selecttitle "Cleanup Scope,radio" \
		--selectvalues "Selected App,$all_apps_label" \
		--selectdefault "Selected App" \
		"${dropdown[@]}" \
		--message "$status_msg" \
		--messageposition top \
		--overlayicon "$ss_icon" \
		--moveable \
		--helpmessage "Choose an app to clean up, or set Cleanup Scope to ALL Apps to remove every staged App Installer, then pick which MDM actions to run." \
		--infobox "## System Info ##\n$model<br>$serial<br>macOS $macos_ver<br>" \
		--checkbox "Cancel Failed MDM Commands,checked" \
		--checkbox "Cancel Pending MDM Commands (not recommended)" \
		--checkbox "Send Blank Push After Cleanup,checked" \
		--checkboxstyle switch,regular \
		--quitkey 0 \
		--button1text "Next" \
		--button2text "Cancel" \
		--width 920 \
		--height 620 \
		--json 2>/dev/null)

	# Anything but Next means they bailed
	if [[ $? -ne 0 ]]; then
		logMe "User cancelled at the picker"
		exitScript 0
	fi

	# Pull each answer out of the JSON
	selected_app=$(echo "$dialog_output" | /usr/bin/jq -r '.["Target Application"].selectedValue // empty')
	cancel_failed=$(echo "$dialog_output" | /usr/bin/jq -r '.["Cancel Failed MDM Commands"]')
	cancel_pending=$(echo "$dialog_output" | /usr/bin/jq -r '.["Cancel Pending MDM Commands (not recommended)"]')
	send_push=$(echo "$dialog_output" | /usr/bin/jq -r '.["Send Blank Push After Cleanup"]')
	cleanup_scope=$(echo "$dialog_output" | /usr/bin/jq -r '.["Cleanup Scope"].selectedValue // empty')

	# Going nuclear beats the dropdown
	if [[ "$cleanup_scope" == "$all_apps_label" ]]; then
		selected_app="$all_apps_label"

	# Picked nothing? Same as Cancel
	elif [[ -z "$selected_app" ]]; then
		logMe "No app picked, treating it like a cancel"
		exitScript 0
	fi
}

# Builds the to-do list shown in the confirm and done windows
buildMessageBody() {
	msg_body="- Target: **$selected_app**  \n"
	[[ "$cancel_failed" == "true" ]] && msg_body+="- Cancel Failed MDM Commands  \n"
	[[ "$cancel_pending" == "true" ]] && msg_body+="- Cancel Pending MDM Commands  \n"
	[[ "$send_push" == "true" ]] && msg_body+="- Send Blank Push  \n"
}

# Last chance to back out before things get deleted
showConfirmPrompt() {
	"$dialog_bin" "${dialog_style[@]}" \
		--message "Are you sure you want to run this cleanup?\n\n$msg_body" \
		--overlayicon warning \
		--height 500 \
		--button1text "Delete" \
		--button2text "Cancel" 2>/dev/null

	# No Delete, no deleting
	if [[ $? -ne 0 ]]; then
		logMe "User cancelled at the confirm prompt"
		exitScript 0
	fi
	logSuccess "User confirmed cleanup"
}

# Lets the user know we're all done
showDonePrompt() {
	"$dialog_bin" "${dialog_style[@]}" \
		--message "The cleanup has finished.<br><br>$msg_body" \
		--ontop \
		--overlayicon "SF=checkmark.circle.fill,color=auto,weight=light,bgcolor=none" \
		--width 920 \
		--quitkey 0 \
		--button1text "OK" 2>/dev/null
}

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Jamf Pro API
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Gets a bearer token using the API client credentials
getAccessToken() {
	access_token=$(/usr/bin/curl -s -X POST "$jamf_url/api/oauth/token" \
		--data-urlencode "client_id=$client_id" \
		--data-urlencode "grant_type=client_credentials" \
		--data-urlencode "client_secret=$client_secret" \
		| /usr/bin/jq -r '.access_token // empty' 2>/dev/null)
}

# Looks up this Mac's Jamf Pro ID and management ID using its hardware UDID
getComputerID() {
	local comp_json

	# The Mac's fingerprint
	udid=$(/usr/sbin/ioreg -rd1 -c IOPlatformExpertDevice | /usr/bin/awk -F'"' '/IOPlatformUUID/{print $4}')

	# Ask Jamf who this is
	comp_json=$(/usr/bin/curl -s -H "Authorization: Bearer $access_token" -H "Accept: application/json" \
		"$jamf_url/api/v1/computers-inventory?section=GENERAL&filter=udid==\"$udid\"")

	jss_id=$(echo "$comp_json" | /usr/bin/jq -r '.results[0].id // empty' 2>/dev/null)
	mgmt_id=$(echo "$comp_json" | /usr/bin/jq -r '.results[0].general.managementId // empty' 2>/dev/null)
}

# Flushes MDM commands by status (Failed, Pending, or Pending+Failed) via the Classic API
flushCommands() {
	local flush_status="$1"
	local http_code

	http_code=$(/usr/bin/curl -s -o /dev/null -w "%{http_code}" -X DELETE \
		-H "Authorization: Bearer $access_token" \
		"$jamf_url/JSSResource/commandflush/computers/id/$jss_id/status/$flush_status")

	# Anything in the 200s is a win
	if [[ "$http_code" == 2* ]]; then
		logSuccess "Flushed $flush_status MDM commands"
	else
		logWarn "Flushing $flush_status MDM commands returned HTTP $http_code"
	fi
}

# Sends a Blank Push via the Jamf Pro API v2 endpoint
sendBlankPush() {
	local http_code

	http_code=$(/usr/bin/curl -s -o /dev/null -w "%{http_code}" -X POST \
		-H "Authorization: Bearer $access_token" \
		-H "Content-Type: application/json" \
		-d "{\"clientManagementIds\":[\"$mgmt_id\"]}" \
		"$jamf_url/api/v2/mdm/blank-push")

	# Poke, poke
	if [[ "$http_code" == 2* ]]; then
		logSuccess "Blank Push sent"
	else
		logWarn "Blank Push returned HTTP $http_code"
	fi
}

# Invalidates the API token
invalidateToken() {
	/usr/bin/curl -s -X POST "$jamf_url/api/v1/auth/invalidate-token" -H "Authorization: Bearer $access_token" >/dev/null
	logMe "API token invalidated"
}

####################################################################################################
#
# Do The Thing
#
####################################################################################################

# Make the log folder and hand it to the user
/bin/mkdir -p "$log_dir"
[[ "$log_dir" == "$user_home"* ]] && /usr/sbin/chown -R "$logged_in_user" "$log_dir"
logMe ""

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Begin Log
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

logMe "================================================================" "banner"
logMe " Jamf App Installers Cleanup" "banner"
logMe "================================================================" "banner"
logMe ""

logSuccess "Logged in user: $logged_in_user"
logSuccess "Model: $model"
logSuccess "Serial: $serial"
logSuccess "macOS: $macos_ver"

# Headless if Jamf handed us an app, otherwise we need a human and swiftDialog
if [[ -n "$target_app" ]]; then
	logMe "Running headless for: $target_app"
elif [[ -z "$logged_in_user" || "$logged_in_user" == "root" || "$logged_in_user" == "loginwindow" ]]; then
	logError "No user logged in"
	exitScript 1
elif [[ ! -x "$dialog_bin" ]]; then
	logError "swiftDialog is not installed at $dialog_bin"
	exitScript 1
fi
logMe ""

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Discover Staged Apps
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

logMe "----------------------------------------------------------------" "banner"
logMe " Discover Staged Apps" "banner"
logMe "----------------------------------------------------------------" "banner"
logMe ""

# No duplicates allowed
typeset -aU found_apps

# Each folder in the cache is a staged app (minus the Jamf prefix)
while read -r item; do
	app_name=$(/usr/bin/basename "$item")
	found_apps+=("${app_name#com.jamf.appinstallers.}")
done < <(/usr/bin/find "$app_installers_dir" -mindepth 1 -maxdepth 1 -type d 2>/dev/null)

# Each App Installers daemon is a staged app too
while read -r plist; do
	app_name=$(/usr/bin/basename "$plist" .plist)
	found_apps+=("${app_name#com.jamf.appinstallers.}")
done < <(/usr/bin/find "$launch_daemons_dir" -name "com.jamf.appinstallers.*.plist")

# Build the comma-separated dropdown list
dropdown_list=""
for app in "${found_apps[@]}"; do
	dropdown_list+=",$app"
	logMe "Found: $app"
done

# Lose the extra comma up front
dropdown_list="${dropdown_list#,}"

# Set the message based on what we found
if [[ ${#found_apps[@]} -eq 0 ]]; then
	logWarn "No staged apps found"
	status_msg="No staged apps were found locally in \`JamfAppInstallers\`. You can still set **Cleanup Scope** to ALL Apps or flush MDM commands."
else
	logSuccess "Found ${#found_apps[@]} staged app(s)"
	status_msg="Found **${#found_apps[@]}** staged app(s) on this Mac. Select a specific app, or set **Cleanup Scope** to ALL Apps to wipe everything."
fi
logMe ""

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Pick Targets
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

logMe "----------------------------------------------------------------" "banner"
logMe " Pick Targets" "banner"
logMe "----------------------------------------------------------------" "banner"
logMe ""

if [[ -n "$target_app" ]]; then
	# Headless gets the dialog defaults
	selected_app="$target_app"
	[[ "$target_app" == "ALL" ]] && selected_app="$all_apps_label"
	cancel_failed="true"
	cancel_pending="false"
	send_push="true"
else
	# Let the human pick
	showCleanupPicker
fi

# An empty pick would match everything, so nope
if [[ -z "$selected_app" ]]; then
	logError "Couldn't read the selected app"
	exitScript 1
fi

logMe "Selection: $selected_app"
logMe "Cancel Failed: $cancel_failed | Cancel Pending: $cancel_pending | Blank Push: $send_push"

# The to-do list for the confirm and done windows
buildMessageBody

# Are we sure? Like, sure sure? (headless is always sure)
[[ -z "$target_app" ]] && showConfirmPrompt
logMe ""

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Local Cache & LaunchDaemon Cleanup
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

logMe "----------------------------------------------------------------" "banner"
logMe " Local Cache & LaunchDaemon Cleanup" "banner"
logMe "----------------------------------------------------------------" "banner"
logMe ""

# Go big or go specific
if [[ "$selected_app" == "$all_apps_label" ]]; then
	file_match="*"
	kill_match="JamfAppInstallers"
else
	file_match="*${selected_app}*"
	kill_match="$selected_app"
fi

# Stop anything still running
/usr/bin/pkill -f "$kill_match" 2>/dev/null

# Send the matching daemons to the shadow realm
while read -r plist; do
	logMe "Unloading $(/usr/bin/basename "$plist")"
	/bin/launchctl bootout system "$plist" 2>/dev/null
	/bin/rm -f "$plist"
done < <(/usr/bin/find "$launch_daemons_dir" -name "com.jamf.appinstallers.${file_match}.plist")

# Burn the matching cache folders down
if [[ -d "$app_installers_dir" ]]; then
	/usr/bin/find "$app_installers_dir" -mindepth 1 -maxdepth 1 -iname "$file_match" -exec /bin/rm -rf {} +
fi
logSuccess "Local cleanup done for $selected_app"
logMe ""

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Jamf Pro API MDM Command Flush
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

logMe "----------------------------------------------------------------" "banner"
logMe " Jamf Pro API MDM Command Flush" "banner"
logMe "----------------------------------------------------------------" "banner"
logMe ""

if [[ "$cancel_failed" != "true" && "$cancel_pending" != "true" && "$send_push" != "true" ]]; then
	# Nothing to do here
	logMe "No MDM actions selected, skipping"

elif [[ -z "$client_id" || -z "$client_secret" || -z "$jamf_url" ]]; then
	# Can't call the API without the keys
	logWarn "Missing Jamf Pro URL or API client credentials, skipping MDM actions"
	msg_body+="- ⚠️ MDM actions skipped (missing API credentials)  \n"

else
	# Knock knock, it's us
	getAccessToken
	if [[ -z "$access_token" ]]; then
		logError "Failed to get Jamf Pro API access token"
		exitScript 1
	fi
	logSuccess "Got Jamf Pro API access token"

	# Figure out which computer we are in Jamf
	getComputerID
	if [[ -z "$jss_id" ]]; then
		logError "Couldn't find computer JSS ID for UDID $udid"
		invalidateToken
		exitScript 1
	fi
	logSuccess "Computer JSS ID: $jss_id"

	# Work out which command piles to flush
	flush_status=""
	[[ "$cancel_failed" == "true" ]] && flush_status="Failed"
	[[ "$cancel_pending" == "true" ]] && flush_status="Pending"
	[[ "$cancel_failed" == "true" && "$cancel_pending" == "true" ]] && flush_status="Pending+Failed"

	# Flush 'em
	[[ -n "$flush_status" ]] && flushCommands "$flush_status"

	# Blank Push needs the management ID
	if [[ "$send_push" == "true" && -n "$mgmt_id" ]]; then
		sendBlankPush
	elif [[ "$send_push" == "true" ]]; then
		logWarn "No management ID found, skipping Blank Push"
	fi

	# Leave no tokens behind
	invalidateToken
fi
logMe ""

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Done
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Victory lap, if anyone's watching
[[ -z "$target_app" ]] && showDonePrompt

####################################################################################################
#
# Exit
#
####################################################################################################

exitScript 0