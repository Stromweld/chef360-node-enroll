# frozen_string_literal: true

# Partial enrollment (Linux and macOS; Windows is not supported): the Node Management Agent, Gohai
# and the Courier Runner run as plain system services from chef_tools_dir_path, without Habitat.
action_class do
  private

  # Decision matrix (enrolled? x upgrade_skills):
  #   not enrolled, any upgrade_skills -> normal partial enrollment (installs the latest skills)
  #   enrolled,     upgrade_skills     -> re-run the partial flow; download_tool_packages only
  #                                       fetches tools that have a newer version
  #   enrolled,     no upgrade_skills  -> nothing to do
  def handle_partial_enroll
    if !node['enroll']['enrolled']
      converge_by('Enrolling_Node') { enroll_node_partial }
    elsif new_resource.upgrade_skills
      converge_by('Upgrading_Skills') { enroll_node_partial }
    else
      new_resource.updated_by_last_action(false)
    end
  end

  def enroll_node_partial
    Chef::Log.info('Beginning partial node enrollment process')
    download_tool_packages

    # Install Node Management Agent and configure it as a system service
    install_node_mgmt_partial

    # Wait till all the skills required file under 'node-management-agent/data/skills/' are created
    wait_till_data_skills_files_are_present

    new_resource.interpreters.each { |interpreter| install_tool(interpreter, false) }

    install_chef_gohai
    install_chef_runner
    Chef::Log.info('Partial node enrollment completed successfully')
  rescue StandardError => e
    Chef::Log.error("Failed to enroll node partially: #{e.message}")
    raise
  end

  def tools_dir
    new_resource.chef_tools_dir_path
  end

  def nodeman_data_dir
    "#{tools_dir}/#{new_resource.nodeman_pkg}/data"
  end

  # Path of the CA cert the agent wrote (https only), '' otherwise
  def partial_ca_cert_path(is_secure)
    is_secure ? "#{nodeman_data_dir}/ca-cert.pem" : ''
  end

  def install_node_mgmt_partial
    manage_nodeman_config_file

    pkg = new_resource.nodeman_pkg
    service_vars = tool_service_vars(pkg, 'run', "#{tools_dir}/#{pkg}/config/config.yaml")
    install_tool(pkg.to_s, true, pkg, service_vars)
  end

  def wait_till_data_skills_files_are_present
    skills = "#{nodeman_data_dir}/skills"
    [
      "#{skills}/#{new_resource.runner_pkg}/config/courier-runner-template",
      "#{skills}/#{new_resource.gohai_pkg}/config/default",
    ].each do |data_file_path|
      ruby_block "wait_for_#{::File.basename(data_file_path)}_file" do
        block { HabHelpers.wait_for_file(data_file_path, timeout: 120) }
        not_if { ::File.exist?(data_file_path) }
      end
    end
  end

  def install_chef_gohai
    pkg = new_resource.gohai_pkg
    is_secure = new_resource.chef_platform_url.start_with?('https')
    config_file_path = "#{tools_dir}/#{pkg}/config/config.toml"
    node_role_link_id = get_node_role_link_id("#{nodeman_data_dir}/skills/#{pkg}/config/default")
    Chef::Log.info("node_role_link_id: #{node_role_link_id}")

    template_vars = {
      log_dir: "#{tools_dir}/#{pkg}/logs",
      node_id: node['enroll']['node_id'],
      chef_platform_url: new_resource.chef_platform_url,
      api_port: new_resource.api_port,
      node_role_link_id: node_role_link_id,
      platform_credential_path: "#{nodeman_data_dir}/chef-gohai-key.pem",
      ca_cert_path: partial_ca_cert_path(is_secure),
      insecure: !is_secure,
    }
    create_tool_config_file(pkg, 'gohai_config.erb', template_vars, 'config.toml')
    install_tool(pkg, true, pkg, tool_service_vars(pkg, 'run', config_file_path))
  end

  def install_chef_runner
    pkg = new_resource.runner_pkg
    is_secure = new_resource.chef_platform_url.start_with?('https')
    config_file_path = "#{tools_dir}/#{pkg}/config/config.yaml"
    node_role_link_id = get_node_role_link_id("#{nodeman_data_dir}/skills/#{pkg}/config/courier-runner-template")
    Chef::Log.info("node_role_link_id: #{node_role_link_id}")

    template_vars = {
      log_dir: "#{tools_dir}/#{pkg}/logs",
      node_id: node['enroll']['node_id'],
      chef_platform_url: new_resource.chef_platform_url,
      data_dir: "#{tools_dir}/#{pkg}/data",
      api_port: new_resource.api_port,
      node_role_link_id: node_role_link_id,
      platform_credential_path: "#{nodeman_data_dir}/courier-runner-key.pem",
      chef_tools_dir_path: tools_dir,
      ca_cert_path: partial_ca_cert_path(is_secure),
      insecure: !is_secure,
    }
    create_tool_config_file(pkg, 'courier_runner_config.erb', template_vars, 'config.yaml')
    install_tool(pkg, true, pkg, tool_service_vars(pkg, '--config', config_file_path))
  end
end
