# frozen_string_literal: true

# _download_packages and _linux_partial_enroll are pulled in by the resource files:
# Chef 19's `use` cannot resolve a `use` issued from inside another partial.
# Partial enrollment on Windows is not supported.

# The action_class block defines helper methods that can be used within the resource's actions.
# Here, it includes the `enroll_node_partial` method, which orchestrates the partial enrollment process
action_class do
  def enroll_node_partial
    Chef::Log.info('Beginning partial node enrollment process')
    download_tool_packages

    # Install Node Management Agent and configure it as a system service
    install_node_mgmt_partial

    # Wait till all the skills required file under 'node-management-agent/data/skills/' are created
    wait_till_data_skills_files_are_present

    # Install Interpreters
    interpreters = new_resource.interpreters
    interpreters.each do |interpreter|
      install_tool(interpreter, false)
    end

    # Install Chef Gohai and configure it as a system service
    install_chef_gohai

    # Install Courier Runner and configure it as a system service
    install_chef_runner
    Chef::Log.info('Partial node enrollment completed successfully')
  rescue StandardError => e
    Chef::Log.error("Failed to enroll node partially: #{e.message}")
    raise
  end
end
