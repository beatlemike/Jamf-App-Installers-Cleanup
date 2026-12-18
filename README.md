<img src="Clear%20App%20Installer%20Cache%20Icon.png" alt="Clear App Installer Cache" width="128">

# Jamf App Installers Cleanup
![platform][platform-Jamf-shield] ![language][language-zshell-shield] ![api][api-Jamf Pro-shield] ![api][api-Jamf Classic-shield] ![ui][ui-swiftDialog-shield]

**macOS** script for use in **Jamf** that clears stuck Jamf App Installers off a Mac computer and flushes its MDM commands so the installs can start fresh.

---

## Overview

| Script | Local Cleanup | Flush MDM Commands | Blank Push | swiftDialog UI | Headless Mode |
|--------|---------------|--------------------|------------|----------------|---------------|
| [Jamf App Installers Cleanup.zsh](Jamf%20App%20Installers%20Cleanup.zsh) | ✅ | ✅ | ✅ | ✅ | ✅ |

---

## Table of Contents

- [What It Does](#what-it-does)
- [Where It Looks](#where-it-looks)
- [How It Works](#how-it-works)
- [Usage](#usage)
- [Notes for Developers](#notes-for-developers)

---

## What It Does

- Finds every staged Jamf App Installer in the local cache and LaunchDaemons
- Removes the cache and LaunchDaemons for one app or for all apps
- Flushes failed and/or pending MDM commands for the Mac computer through the Jamf Pro API
- Sends a Blank Push so scoped App Installers kick off again
- Runs with a swiftDialog picker, or headless when an app is passed in Parameter 8

---

## Where It Looks

**App Installers cache:**
```
/Library/Application Support/JamfAppInstallers/
```

**System-level paths:**
- `/Library/LaunchDaemons/com.jamf.appinstallers.*.plist`
- `/Library/Preferences/com.jamfsoftware.jamf.plist` (reads `jss_url` when Parameter 4 is blank)
- `/usr/local/bin/dialog`
- `/Library/Logs/<Parameter 7>/` (log location when no one is logged in)

**User paths (logged-in user only):**
- `~/Library/Logs/<Parameter 7>/`

**Jamf Pro API endpoints:**
- `/api/oauth/token`
- `/api/v1/computers-inventory`
- `/JSSResource/commandflush/computers/id/<id>/status/<status>`
- `/api/v2/mdm/blank-push`
- `/api/v1/auth/invalidate-token`

**Log file:**
```
~/Library/Logs/<Parameter 7>/Jamf App Installers Cleanup <date>.log
```

---

## How It Works

1. **Gather Info**
   - Gets the logged-in user, model, serial, and macOS version
   - If Parameter 8 has an app, switches to headless mode
   - Otherwise, exits if no one is logged in or swiftDialog isn't installed

2. **Discover Staged Apps**
   - Reads folder names in the App Installers cache and `com.jamf.appinstallers.*` LaunchDaemon names
   - Strips the `com.jamf.appinstallers.` prefix and removes duplicates

3. **Pick Targets**
   - **Interactive:** shows a picker with a **Cleanup Scope** radio (Selected App or ALL APPS), an app dropdown, and switches for the MDM actions
   - Leaving the dropdown empty on Selected App exits the same as Cancel
   - A confirm window lists everything that's about to happen before anything is deleted
   - **Headless:** uses the app from Parameter 8 (or `ALL`), flushes Failed commands, and sends a Blank Push

4. **Local Cleanup**
   - Stops any matching installer processes
   - Unloads and deletes matching LaunchDaemons
   - Deletes matching folders from the App Installers cache

5. **MDM Actions**
   - Skipped if none were picked, or if the API URL or credentials are missing
   - Gets a bearer token, then looks up the Mac computer in Jamf Pro by hardware UDID
   - Flushes Failed, Pending, or both through the Classic API
   - Sends a Blank Push through the v2 endpoint using the management ID
   - Invalidates the token

6. **Done**
   - Shows a done window with the same list (interactive only)
   - Logs a closing banner with the exit code

---

## Usage

Intended to be deployed as a Jamf policy:

- Must be run as root
- Interactive: Software Center, with Parameter 8 left blank
- Headless: any policy trigger, with an app name or `ALL` in Parameter 8
- Interactive mode requires a logged-in user and swiftDialog
- Requires macOS 15 or later (uses `/usr/bin/jq`)
- MDM actions require a Jamf Pro API client that can read computers, flush MDM commands, and send Blank Push commands

**Parameters:**

| Parameter | Variable | Description | Default |
|-----------|----------|-------------|---------|
| 4 | `jamf_url` | Jamf Pro URL | Auto-detected from `com.jamfsoftware.jamf.plist` |
| 5 | `client_id` | Jamf Pro API Client ID | `None` |
| 6 | `client_secret` | Jamf Pro API Client Secret | `None` |
| 7 | `log_folder` | Subfolder inside `Logs` for the log file | `YourOrg` |
| 8 | `target_app` | App to clean up headless, or `ALL` for every app; blank shows the dialogs | `None` |

---

## Notes for Developers

- All logging goes through `logMe`, `logSuccess`, `logWarn`, and `logError`, and every exit goes through `exitScript`
- The API calls (`getAccessToken`, `getComputerID`, `flushCommands`, `sendBlankPush`, `invalidateToken`) are standalone functions so they can be reused. They rely on `jamf_url`, `client_id`, `client_secret`, `access_token`, `jss_id`, and `mgmt_id`, so call them in order
- swiftDialog uses each checkbox label as its JSON key, so if a label changes, the matching `jq` line has to change too
- swiftDialog checkbox labels don't render markdown, and the checkbox style is set once for the whole window, which is why the nuclear option is a radio and not a checkbox
- App matching is loose (`*AppName*`) and `pkill -f` matches anywhere in a process's command line, so keep app names specific (e.g. `MicrosoftEdge`, not `Microsoft`)
- `ALL` in Parameter 8 is case-sensitive
- ALL APPS empties the App Installers cache folder but leaves the folder itself; Jamf recreates its contents as needed

[platform-Jamf-shield]: https://img.shields.io/badge/platform-Jamf-blue
[language-zshell-shield]: https://img.shields.io/badge/language-zshell-green
[api-Jamf Pro-shield]: https://img.shields.io/badge/api-Jamf_Pro-purple
[api-Jamf Classic-shield]: https://img.shields.io/badge/api-Jamf_Classic-purple
[ui-swiftDialog-shield]: https://img.shields.io/badge/ui-swiftDialog-yellow