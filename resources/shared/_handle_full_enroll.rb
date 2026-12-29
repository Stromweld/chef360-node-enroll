# frozen_string_literal: true

# The platform partials (_win_full_enroll / _linux_full_enroll) are pulled in by the resource files:
# Chef 19's `use` cannot resolve a `use` issued from inside another partial.

# The action_class block defines helper methods that can be used within the resource's actions.
# Here, it includes the `enroll_node_full` method, which orchestrates the full enrollment process
# by calling `install_hab_full` and `install_node_mgmt_full`.
action_class do
  def enroll_node_full
    Chef::Log.info('Beginning full node enrollment process')
    install_hab_full
    install_node_mgmt_full
    Chef::Log.info('Full node enrollment completed successfully')
  rescue StandardError => e
    Chef::Log.error("Failed to enroll node fully: #{e.message}")
    raise
  end
end
