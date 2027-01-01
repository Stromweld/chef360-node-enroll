### Overview

The `node_management_enroll` custom resource is designed to streamline the process of enrolling nodes into a Chef-360 platform. This resource automates the configuration and setup required to ensure nodes are properly registered and managed by the Chef platform's node management service.

### Supported platforms and versions
- Chef Infra Client 19.1 or later (cookbook 2.0+; use 1.x for Chef 17.3 - 18.x)
- Habitat 2.x only. The `hab` CLI ships with Chef Infra Client 19; the cookbook installs `chef/hab-sup`, `chef/hab-launcher` (and `chef/windows-service` on Windows) from the `chef` origin, `base` channel.
- A Habitat 2.x Builder (see [Habitat Builder requirements](#habitat-builder-requirements)). Chef 360's built-in Builder only serves Habitat 1.6 and cannot be used.
- RHEL 8, 9, 10; Ubuntu 22.04, 24.04, 26.04; SLES 15.7, 16.0, 16.1; macOS 15, 26, 27; Windows Server 2019, 2022, 2025

### Enrollment and Enrollment Levels
Enrollment is the process that enables Chef 360 to interact with and potentially manage your node. The enrollment status level determines the extent of management and control Chef 360 has over the node. This level indicates the type and degree of management capabilities available.

The `node_management_enroll` resource supports two levels of enrollment:

1. **Full Enrollment**: Chef 360 has both Node Management and Habitat installed on the node, running as a Habitat supervised service. This level allows Chef 360 to manage skill credentials, settings, installation, upgrades, and removal.

2. **Partial Enrollment**: Chef 360 has Node Management running on the node, but as a native service (not under the Habitat supervisor or package manager). This level allows for the detection of native skills and skill credential management but does not support skill installation, upgrades, or configuration. This is suitable for nodes that do not support Habitat but require a specific skill like Courier Runner.

The resource is a single file (`resources/node_management_enroll.rb`) for all platforms and has two actions on every platform: `:enroll` (default) and `:reenroll` (marks the node as not enrolled and runs the enrollment again, honoring `enroll_type`). Full enrollment is supported on Linux and Windows, partial enrollment on Linux and macOS; macOS full and Windows partial raise a 'not supported' error for both actions.

### Resource Properties

| Property           | Description                                                                                                      | Valid Value                                           | Default Value                  |
|--------------------|----------------------------------------------------------------------------------------------------------------|-------------------------------------------------------|--------------------------------|
| `chef_platform_url`| The fully qualified domain name (FQDN) URL for the Chef 360 platform.                                             | A FQDN which must be accessible from the client node. | None                           |
| `api_port`         | The API port configured in the Chef 360 platform.                                                                | A valid port number.                                  | `31000`                        |
| `access_key`       | Access key for secure communication with Chef 360. Store securely (e.g., Encrypted Chef data bags, Vault).      | Valid token                                           | None                           |
| `secret_key`       | Secret key for secure communication with Chef 360. Store securely (e.g., Encrypted Chef data bags, Vault).      | Valid token                                           | None                           |
| `cohort_id`        | A UUID representing a cohort. It provides all required skills and settings to the assigned node.               | UUID                                                  | None                           |
| `hab_builder_url`  | URL of a Habitat 2.x Builder (on-prem synced, or the public Builder with `hab_auth_token`). Not Chef 360's built-in Builder (1.6 only).                                                          | Valid URL                                             | `https://bldr.habitat.sh`      |
| `working_dir_path` | No longer used for the version lookup (read in memory since 2.0); kept for compatibility. | A valid directory with read and write permission.     | `/tmp`                         |
| `root_ca`          | Root certificate used for SSL/TLS communication. Only required for secure env                                                                | A valid root certificate                              | None                           |
| `ssl_verify_mode`  | SSL verification mode for the Chef 360 API calls. `verify_peer` now really verifies the server certificate against the system store, every `*.crt`/`*.pem` in chef-client's `trusted_certs_dir` (as chef-client does for its own HTTPS) and the `root_ca` property if set. `verify_none` skips verification. The 1.x default remains `:verify_none`. | `:verify_none`, `:verify_peer` | `:verify_none` |
| `upgrade_skills`   | For partial enrollment. If true, an enrolled node checks for newer skill versions and installs them; a node that is not yet enrolled is enrolled normally. Installed skills are not contacted when false.                 | `'true'` or `'false'`                                 | `false`                        |
| `hab_auth_token`   | Optional Habitat Builder auth token. Needed only to install `chef/*` (Habitat 2.x) and `core` `base*` packages from the public Builder (`https://bldr.habitat.sh`). Marked sensitive; passed as `HAB_AUTH_TOKEN` to the `hab` CLI installs only when `hab_builder_url` is the public Builder. On-prem/other builders never receive it, and the Supervisor never gets it. | String | None |
| `agent_origin`     | Habitat origin of the node-management agent package.                                                            | String                                                | `AGENT_BLDR_ORIGIN` env var, else `chef-platform` |
| `agent_channel`    | Habitat channel of the agent package.                                                                           | String                                                | `AGENT_BLDR_CHANNEL` env var, else `stable` |
| `upgrade_supervisor` | Upgrade the Habitat Supervisor when a newer one is available. | `true` or `false`                       | `true`                         |
| `node_role_id` | Role ID assigned on enrollment (formerly `node['enroll']['node_role_id']`). | UUID | `633daf9a-7aa8-4851-9b7d-88b12be9a87b` |
| `tools` | Tool packages (formerly `node['enroll']['tools']`). | Array of strings | `chef-gohai courier-client inspec_interpreter node-management-agent restart-interpreter shell-interpreter chef-client-interpreter` |
| `interpreters` | Interpreter packages (formerly `node['enroll']['interpreters']`). | Array of strings | `shell-interpreter inspec-interpreter restart-interpreter chef-client-interpreter` |
| `nodeman_pkg` | Node-management agent package (formerly `node['enroll']['nodeman_pkg']`). | String | `node-management-agent` |
| `runner_pkg` | Courier runner package (formerly `node['enroll']['runner_pkg']`). | String | `courier-runner` |
| `gohai_pkg` | Gohai package (formerly `node['enroll']['gohai_pkg']`). | String | `chef-gohai` |
| `template_cookbook` | Cookbook owning the templates (formerly `node['enroll']['cookbook_name']`; renamed because `cookbook_name` is reserved by Chef resources). | String | `chef360-node-enroll` |
| `node_guid_file` | Path of the node GUID file (formerly `node['enroll']['node_guid_file']`). | File path | `/hab/svc/<nodeman_pkg>/data/node_guid`; `c:\hab\svc\<nodeman_pkg>\data\node_guid` on Windows |

### Obtaining `root_ca`
1) **Self-Signed Environment**: Run the below command on the host where Chef 360 server is installed:
```sh
kubectl get secret --namespace <<namespace>> common-generated-certs -o jsonpath="{.data['ca\.crt']}" | base64 -d
```
2) **Custom Certificate**: Use the same `root_ca` that was used while configuring the Chef 360 API/UI section.
3) **Chef 360 SaaS**: Copy of the Chef 360 SaaS public key and add it to your wrapper cookbook:

  ```
  -----BEGIN CERTIFICATE-----
  MIIDXzCCAkegAwIBAgILBAAAAAABIVhTCKIwDQYJKoZIhvcNAQELBQAwTDEgMB4
  GA1UECxMXR2xvYmFsU2lnbiBSb290IENBIC0gUjMxEzARBgNVBAoTCkdsb2JhbF
  NpZ24xEzARBgNVBAMTCkdsb2JhbFNpZ24wHhcNMDkwMzE4MTAwMDAwWhcNMjkwM
  zE4MTAwMDAwWjBMMSAwHgYDVQQLExdHbG9iYWxTaWduIFJvb3QgQ0EgLSBSMzET
  MBEGA1UEChMKR2xvYmFsU2lnbjETMBEGA1UEAxMKR2xvYmFsU2lnbjCCASIwDQY
  JKoZIhvcNAQEBBQADggEPADCCAQoCggEBAMwldpB5BngiFvXAg7aEyiie/QV2Ec
  WtiHL8RgJDx7KKnQRfJMsuS+FggkbhUqsMgUdwbN1k0ev1LKMPgj0MK66X17YUh
  hB5uzsTgHeMCOFJ0mpiLx9e+pZo34knlTifBtc+ycsmWQ1z3rDI6SYOgxXG71uL
  0gRgykmmKPZpO/bLyCiR5Z2KYVc3rHQU3HTgOu5yLy6c+9C7v/U9AOEGM+iCK65
  TpjoWc4zdQQ4gOsC0p6Hpsk+QLjJg6VfLuQSSaGjlOCZgdbKfd/+RFO+uIEn8rU
  AVSNECMWEZXriX7613t2Saer9fwRPvm2L7DWzgVGkWqQPabumDk3F2xmmFghcCA
  wEAAaNCMEAwDgYDVR0PAQH/BAQDAgEGMA8GA1UdEwEB/wQFMAMBAf8wHQYDVR0O
  BBYEFI/wS3+oLkUkrk1Q+mOai97i3Ru8MA0GCSqGSIb3DQEBCwUAA4IBAQBLQNv
  AUKr+yAzv95ZURUm7lgAJQayzE4aGKAczymvmdLm6AC2upArT9fHxD4q/c2dKg8
  dEe3jgr25sbwMpjjM5RcOO5LlXbKr8EpbsU8Yt5CRsuZRj+9xTaGdWPoO4zzUhw
  8lo/s7awlOqzJCK6fBdRoyV3XpYKBovHd7NADdBj+1EbddTKJd+82cEHhXXipa0
  095MJ6RMG3NzdvQXmcIfeg7jLQitChws/zyrVQ4PkX4268NXSb7hLi18YIvDQVE
  TI53O9zJrlAGomecsMx86OyXShkDOOyyGeMlhLxS67ttVb9+E7gUJTb0o2HLO02
  JQZR7rkpeDMdmztcpHWD9f
  -----END CERTIFICATE-----
  ```

### Example Usage
      
```ruby
node_management_enroll 'Enroll Node' do
  chef_platform_url '<CHEF-360-FQDN>'
  enroll_type 'full/partial'
  api_port '<API_PORT>'
  access_key '<ACCESS_KEY>'
  secret_key '<SECRET_KEY>'
  cohort_id '<COHORT_ID>'
  hab_builder_url '<HABITAT_BUILDER_URL>'
  working_dir_path '<VALID_DIR_PATH>'
  root_ca '<ROOT_CA_PEM>'
  ssl_verify_mode <:verify_none/:verify_peer>
  upgrade_skills <false/true>
end
```
      

### Habitat Builder requirements
- Habitat 2.x only. `hab` comes with Chef Infra Client 19 (the resource fails with a clear error if it is missing). The cookbook installs `chef/hab-sup`, `chef/hab-launcher` and, on Windows, `chef/windows-service` from origin `chef`, channel `base`. `core/cacerts` comes from `core`, channel `base`.
- **Chef 360's built-in Builder only serves Habitat 1.6 and cannot be used.** Set `hab_builder_url` to a Habitat 2.x Builder: an on-prem Builder synced with the `chef/*`, `core/cacerts` and `chef-platform/node-management-agent` packages, or the public Builder `https://bldr.habitat.sh`.
- `hab_auth_token` is needed only for the public Builder (`chef/*` and core `base*` channels). It is exported only to the `hab` CLI installs and only when `hab_builder_url` is the public Builder; other Builders never receive it, and the Supervisor never gets it (the agent is loaded with `--strategy none`; it is never written to the systemd unit or Windows service config).
- The node-management agent (`chef-platform/node-management-agent`) is published to the `stable` channel only.
- Air-gapped: point `hab_builder_url` at an on-prem Builder hosting the packages above.

Upgrading from 1.x: see [documentation/migration.md](documentation/migration.md).

### Generating Access Key and Secret Key

To generate an access key and secret key, follow the steps below.

> **Note:**  
> Ensure you run this command on a Chef Workstation that is registered with the Chef 360 server.

#### Command

Use the following CLI command to generate an access key and secret key:

```bash
chef-platform-auth-cli user-account self create-token --body '{"expiration": "EXPIRATION_DATE", "name": "ANY_TOKEN_NAME"}' --profile VALID_PROFILE_NAME
```

#### Example Response

```json
{
  "item": {
    "accessKey": "6QIUKP4WIXD4RVAF0BQ3",
    "expiration": "2027-12-31T11:42:23-05:00",
    "id": "bcba5b7a-fb0b-4a62-b442-7ba7bda5e05a",
    "name": "CI-CD Token",
    "role": {
      "id": "5fcb0235-1e56-4ece-8857-404a5d39a290",
      "name": "tenant-admin"
    },
    "secretKey": "x6aCg1NckQoLsQnere26fmGgD0RiWOrf4RNXBhlg"
  }
}
```

#### Important Notes

- The `--profile` you use in the command must have the **node-manager** role assigned to it.
- Replace `EXPIRATION_DATE` with the desired expiration timestamp (e.g., `2027-12-31T11:42:23-05:00`).
- Replace `ANY_TOKEN_NAME` with a meaningful token name for easy identification.
- Replace `VALID_PROFILE_NAME` with the name of a valid profile configured on your workstation.
 

## HTTP behavior

Calls to Chef 360 use 10s open / 60s read / 60s write timeouts. Network errors, HTTP 5xx and 429 are retried up to 3 attempts total with 2s/4s backoff (the request is re-sent each time). Other 4xx responses and TLS errors fail immediately. Logs and errors contain only method, host, path, status and reason phrase, never headers or bodies.
