# Policy: GitHub Actions workflow security requirements.
# Enforced in CI and locally via `just policy`.
package main

import rego.v1

is_workflow if input.jobs

# YAML parsers may read the workflow `on:` key as boolean true.
triggers := input.on if is_workflow

triggers := input[true] if {
	is_workflow
	not input.on
}

has_trigger(name) if triggers[name]

has_trigger(name) if triggers == name

has_trigger(name) if {
	is_array(triggers)
	name in triggers
}

deny contains msg if {
	is_workflow
	has_trigger("pull_request_target")
	msg := "pull_request_target must not be used: untrusted contributions are validated with pull_request"
}

deny contains msg if {
	is_workflow
	not input.permissions
	msg := "workflow must declare explicit minimal top-level permissions"
}

deny contains msg if {
	is_workflow
	input.permissions == "write-all"
	msg := "workflow permissions must be minimal, not write-all"
}

deny contains msg if {
	some job_name, job in input.jobs
	job.permissions == "write-all"
	msg := sprintf("job '%s': permissions must be minimal, not write-all", [job_name])
}

deny contains msg if {
	some job_name, job in input.jobs
	some step in job.steps
	step.uses
	not startswith(step.uses, "./")
	not regex.match(`^[^@]+@[0-9a-f]{40}(\s*#.*)?$`, step.uses)
	msg := sprintf("job '%s': action '%s' must be pinned to a full immutable commit SHA", [job_name, step.uses])
}

deny contains msg if {
	some job_name, job in input.jobs
	not job["timeout-minutes"]
	msg := sprintf("job '%s': timeout-minutes is required", [job_name])
}

deny contains msg if {
	some job_name, job in input.jobs
	runner := sprintf("%v", [job["runs-on"]])
	contains(lower(runner), "self-hosted")
	msg := sprintf("job '%s': self-hosted runners are prohibited", [job_name])
}

deny contains msg if {
	some job_name, job in input.jobs
	job.container.options
	contains(job.container.options, "--privileged")
	msg := sprintf("job '%s': privileged containers are prohibited", [job_name])
}

deny contains msg if {
	some job_name, job in input.jobs
	some step in job.steps
	step.uses
	startswith(step.uses, "actions/checkout@")
	not step.with["persist-credentials"] == false
	msg := sprintf("job '%s': actions/checkout must set persist-credentials: false", [job_name])
}
