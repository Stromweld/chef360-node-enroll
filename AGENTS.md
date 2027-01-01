# AGENTS.md

Guidance for AI agents and contributors working in this repo.

## Purpose
Chef cookbook providing the `node_management_enroll` custom resource (actions `:enroll`, `:reenroll`) that enrolls nodes into Chef 360. 2.0 supports Chef Infra Client >= 19.1 and Habitat 2.x only (breaking vs 1.x; see documentation/migration.md).

## Layout
- `resources/` - single `node_management_enroll.rb` (properties + actions; platform dispatched when the action runs) plus `_partial/` action_class partials (each < 250 lines)
- `libraries/` - helper modules (e.g. Habitat origin/channel helpers)
- `templates/`, `files/` - templates and static files (no `attributes/` dir: former `node['enroll']` keys are resource properties)
- `documentation/migration.md` - 1.x -> 2.0 migration guide
- `spec/` - ChefSpec (`spec/spec_helper.rb`, `spec/unit/resources/`)
- `test/cookbooks/test/` - Kitchen test cookbook; `test/integration/` - InSpec
- `kitchen.yml` (Vagrant), `kitchen.dokken.yml` (Dokken), one `Policyfile.rb` with named run lists

## Conventions
- Resource-driven: logic lives in custom resources, not recipes (no `recipes/` or `attributes/` dir in the main cookbook; the test cookbook keeps its own).
- Ruby: 2-space indent, `# frozen_string_literal: true` in new files.
- Lint with cookstyle only. Never use rubocop-chef.
- Non-breaking within 2.x: keep resource/property names, defaults, actions. The former node['enroll'] keys (node_role_id, tools, interpreters, nodeman_pkg, runner_pkg, gohai_pkg, node_guid_file) are properties with the same names/defaults; node['enroll']['cookbook_name'] is the `template_cookbook` property (`cookbook_name` is reserved by Chef resources).
- release-please manages releases: do NOT edit `version` in metadata.rb or CHANGELOG.md.
- Commits are signed off (`git commit -s`), conventional-commit style.
- Public text (PRs, issues, comments) ends with only the footer: `*Assisted by AI*`.
- Never commit secrets/tokens.

## Test commands
```sh
export PATH=/opt/homebrew/bin:$PATH   # Chef Workstation
cookstyle
chef exec rspec spec/unit/libraries   # then: spec/run_each.sh (whole spec/unit in one process)
KITCHEN_LOCAL_YAML=kitchen.dokken.yml kitchen test            # Dokken (Linux)
kitchen test                                                  # Vagrant
```
ChefSpec: one resource serves every platform (dispatch happens inside the actions), so all platform specs run in a single process (`spec/run_each.sh`). Both actions, `:enroll` and `:reenroll`, exist on every platform; macOS full and Windows partial raise a clear 'not supported' error. Keep `use` calls in the resource file only and helper methods `private` in `action_class`.
Suites (`default` = partial enroll, `full`) select Policyfile named run lists at the suite level in the kitchen files. Kitchen uses Chef 19 only (`chef_version: '19'` in Dokken, `product_version: '19'` in Vagrant). Test recipes preinstall nothing (`hab` ships with Chef 19) and read `HAB_BUILDER_URL` / `HAB_AUTH_TOKEN` from ENV at run time (a Habitat 2.x builder is required; never hardcode). Dokken covers Linux only; Windows and macOS are covered by ChefSpec.

## Habitat facts (verified on public Builder, 2026-12-28)
- Habitat 2.x only. `hab` ships with Chef Infra Client 19; if missing, raise "Habitat 2.x `hab` must be installed (it ships with Chef Infra Client 19)". The cookbook installs `hab-sup`, `hab-launcher` and `windows-service` from origin `chef`, channel `base` (also in `stable`). `core/cacerts` stays in `core` (channel `base`).
- The auth token is needed only on public SaaS Builder (`https://bldr.habitat.sh`) for `chef/*` and core `base*` channels. Any other builder URL = no token. The cookbook sets `HAB_AUTH_TOKEN` only on CLI installs (public builder only); the Supervisor never gets it (agent loaded with `--strategy none`).
- Chef 360's built-in builder (`/hab/builder/v1/`) hosts ONLY Habitat 1.6: not usable. A Habitat 2.x builder (on-prem synced, or public + token) is required. On-prem `https://bldr.hemminger.family` is anonymous and hosts chef/hab* 2.1.23, core/cacerts, chef/windows-service, chef-platform/node-management-agent.
- `chef-platform/node-management-agent`: `stable` channel only (no `base`).
- Builder API: `/v1/depot/channels/<o>/<ch>/pkgs/<p>/latest` defaults to linux target; add `?target=x86_64-windows` for Windows.
- Do not use chef's `habitat_sup`/`habitat_install` (hardcode `core/*`); use `habitat_package` with explicit origin/channel. `chef_client_hab_ca_cert` (Chef 19.1+) resolves core/cacerts from dependencies; use it only where it fits the current CA handling.
