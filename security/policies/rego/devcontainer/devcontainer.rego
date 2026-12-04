# Policy: Dev Container hardening requirements.
# Enforced in CI and locally via `just policy`.
package main

import rego.v1

deny contains msg if {
	input.privileged == true
	msg := "privileged development containers are prohibited"
}

deny contains msg if {
	count(input.capAdd) > 0
	msg := "Linux capabilities must not be added to the development container"
}

deny contains msg if {
	not "no-new-privileges:true" in input.securityOpt
	msg := "securityOpt must include no-new-privileges:true"
}

deny contains msg if {
	not "--cap-drop=ALL" in input.runArgs
	msg := "runArgs must drop all Linux capabilities (--cap-drop=ALL)"
}

deny contains msg if {
	some arg in input.runArgs
	contains(arg, "docker.sock")
	msg := "the Docker engine socket must never be mounted"
}

deny contains msg if {
	some mount in object.get(input, "mounts", [])
	contains(sprintf("%v", [mount]), "docker.sock")
	msg := "the Docker engine socket must never be mounted"
}

deny contains msg if {
	some mount in object.get(input, "mounts", [])
	contains(sprintf("%v", [mount]), ".ssh")
	msg := "private SSH key directories must never be mounted"
}

deny contains msg if {
	not input.remoteUser
	msg := "a non-root remoteUser must be configured"
}

deny contains msg if {
	input.remoteUser == "root"
	msg := "the development container must not run as root"
}

deny contains msg if {
	some ext in input.customizations.vscode.extensions
	lower(ext) == "github.copilot"
	msg := "the deprecated standalone GitHub Copilot extension must not be installed (use GitHub.copilot-chat)"
}
