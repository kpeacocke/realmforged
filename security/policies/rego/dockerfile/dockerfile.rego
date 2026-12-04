# Policy: Dockerfile security requirements.
# Input shape: flat array of instruction objects (conftest dockerfile
# parser as presented to `conftest test`).
package main

import rego.v1

instructions contains instruction if {
	some instruction in input
	instruction.Cmd
}

stage_names contains name if {
	some instruction in instructions
	instruction.Cmd == "from"
	count(instruction.Value) >= 3
	lower(instruction.Value[1]) == "as"
	name := instruction.Value[2]
}

deny contains msg if {
	some instruction in instructions
	instruction.Cmd == "add"
	msg := "ADD is prohibited; use COPY for local files"
}

deny contains msg if {
	some instruction in instructions
	instruction.Cmd == "from"
	image := instruction.Value[0]
	not startswith(image, "${")
	not image in stage_names
	not contains(image, "@sha256:")
	msg := sprintf("FROM '%s' must be pinned by digest or reference a build stage", [image])
}

deny contains msg if {
	some instruction in instructions
	instruction.Cmd == "from"
	image := instruction.Value[0]
	endswith(image, ":latest")
	msg := sprintf("FROM '%s' uses a mutable latest reference", [image])
}

deny contains msg if {
	some instruction in instructions
	instruction.Cmd == "arg"
	some value in instruction.Value
	startswith(value, "BASE_IMAGE=")
	not contains(value, "@sha256:")
	msg := "ARG BASE_IMAGE default must be pinned by digest"
}

deny contains msg if {
	some instruction in instructions
	instruction.Cmd == "run"
	some value in instruction.Value
	regex.match(`curl[^|]*\|\s*(ba)?sh`, value)
	msg := "curl-to-shell installation is prohibited"
}

deny contains msg if {
	some instruction in instructions
	instruction.Cmd == "user"
	instruction.Value[0] == "root"
	msg := "the final USER must not be root"
}

has_nonroot_user if {
	some instruction in instructions
	instruction.Cmd == "user"
	instruction.Value[0] != "root"
}

deny contains msg if {
	not has_nonroot_user
	msg := "a non-root USER instruction is required"
}
