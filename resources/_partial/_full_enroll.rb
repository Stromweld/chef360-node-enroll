# frozen_string_literal: true

# Full (Habitat based) enrollment; the platform partials _full_enroll_linux / _full_enroll_windows
# provide the OS specific steps. The `use` calls live in the resource file only: Chef 19's `use`
# cannot resolve a `use` issued from inside another partial.
action_class do
  private

  # Orchestrates the full enrollment: Habitat (Supervisor) first, then the Node Management Agent.
  def enroll_node_full
    Chef::Log.info('Beginning full node enrollment process')
    install_hab_full
    install_node_mgmt_full
    Chef::Log.info('Full node enrollment completed successfully')
  rescue StandardError => e
    Chef::Log.error("Failed to enroll node fully: #{e.message}")
    raise
  end

  def install_hab_full
    HabHelpers.reset_installed_major!
    # hab ships with Chef Infra Client 19; fail early with a clear message when it is absent
    HabHelpers.require_hab!
    if platform?('windows')
      install_hab_full_windows
    else
      install_hab_full_linux
    end
  end

  def install_node_mgmt_full
    with_hab_env do
      install_node_agent_package

      manage_nodeman_config_file

      load_node_agent_service
    end
  end
end
