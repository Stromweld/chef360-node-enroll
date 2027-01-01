# Migrating from 1.x to 2.0

2.0 is a breaking release.

## Requirements

| | 1.x | 2.0 |
|---|---|---|
| Chef Infra Client | 17.3 - 18.x | **>= 19.1** |
| Habitat | 1.6 and 2.x | **2.x only** |

## Breaking changes

- Chef Infra Client older than 19.1 is not supported (`chef_version '>= 19.1'`). Stay on 1.x for Chef 17.3 - 18.x.
- Habitat 1.x is not supported. All 1.x code paths (`core` origin for `hab`/`hab-sup`/`hab-launcher`/`windows-service`, `stable` channel for them, the 1.x `upgrade_supervisor` warning logic) are removed.
- The three per-OS resource files (`node_management_enroll_{linux,mac,windows}.rb`) are one resource file, `resources/node_management_enroll.rb` (resource name and properties unchanged; the platform is dispatched when the action runs). `:enroll` and `:reenroll` now exist on every platform (1.x: `:reenroll` on Linux only); `:reenroll` honors `enroll_type` (macOS full and Windows partial raise a 'not supported' error for both actions).
- Property validation is stricter: `enroll_type` must be `full` or `partial` (case-insensitive; the error is now a property validation error), `api_port` digits only, `hab_builder_url` an `http(s)://` URL, `nodeman_pkg`/`runner_pkg`/`gohai_pkg`/`template_cookbook` only letters, digits, `.`, `_`, `-`, `tools`/`interpreters` lists of non-empty strings. A trailing `/` on `chef_platform_url` is stripped.
- `hab` is no longer downloaded from Chef 360 (`habdownload` is removed). It ships with Chef Infra Client 19. If it is missing the resource fails with: "Habitat 2.x `hab` must be installed (it ships with Chef Infra Client 19)".
- `hab-sup`, `hab-launcher` (and `windows-service` on Windows) are installed by the cookbook from origin `chef`, channel `base`.
- `attributes/default.rb` is removed. The former `node['enroll'][...]` attributes are now properties of `node_management_enroll`.
- Chef 360's built-in Builder only serves Habitat 1.6 and cannot be used. A Habitat 2.x Builder is required (see below).

## Attribute -> property mapping

Names and defaults are unchanged.

| Removed attribute | Property | Default |
|---|---|---|
| `node['enroll']['node_role_id']` | `node_role_id` | `633daf9a-7aa8-4851-9b7d-88b12be9a87b` |
| `node['enroll']['tools']` | `tools` | `chef-gohai courier-client inspec_interpreter node-management-agent restart-interpreter shell-interpreter chef-client-interpreter` |
| `node['enroll']['interpreters']` | `interpreters` | `shell-interpreter inspec-interpreter restart-interpreter chef-client-interpreter` |
| `node['enroll']['nodeman_pkg']` | `nodeman_pkg` | `node-management-agent` |
| `node['enroll']['runner_pkg']` | `runner_pkg` | `courier-runner` |
| `node['enroll']['gohai_pkg']` | `gohai_pkg` | `chef-gohai` |
| `node['enroll']['cookbook_name']` | `template_cookbook` (renamed: `cookbook_name` is reserved by Chef resources) | `chef360-node-enroll` |
| `node['enroll']['node_guid_file']` | `node_guid_file` | `/hab/svc/<nodeman_pkg>/data/node_guid` (`c:\hab\svc\<nodeman_pkg>\data\node_guid` on Windows) |

Before:

```ruby
default['enroll']['nodeman_pkg'] = 'my-agent'
```

After:

```ruby
node_management_enroll 'Enroll Node' do
  nodeman_pkg 'my-agent'
  # ...
end
```

## Habitat 2.x Builder

- Public Builder `https://bldr.habitat.sh`: set `hab_auth_token` (needed for `chef/*` and core `base*` channels). The token is used only for `hab` CLI installs from the public Builder, never sent to other Builders, and never written to the Supervisor unit/service config.
- On-prem Builder: anonymous, no token. It must host `chef/hab-sup`, `chef/hab-launcher` (`base`), `chef/windows-service` (`base`, Windows), `core/cacerts` (`base`) and `chef-platform/node-management-agent` (`stable`).
- Chef 360 built-in Builder (`https://<chef360>/hab/builder/v1/`): Habitat 1.6 only, not usable with 2.0.

## Upgrade steps

1. Upgrade Chef Infra Client to 19.1 or later on the nodes.
2. Provide a Habitat 2.x Builder and set `hab_builder_url` (and `hab_auth_token` for the public Builder).
3. Move any `node['enroll'][...]` overrides to resource properties.
4. Remove references to the 1.x Habitat origins and `habdownload` from wrapper cookbooks.
