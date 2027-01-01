# frozen_string_literal: true

# Node Management Agent config (user.toml, key, guid, config.yaml) and per-tool config files.
action_class do
  private

  def create_tool_config_file(tool_name, service_template_source, service_template_vars, config_file_name)
    tool_dir = "#{new_resource.chef_tools_dir_path}/#{tool_name}"
    config_file = "#{tool_dir}/config/#{config_file_name}"

    %w(data config logs).each do |sub|
      directory "#{tool_dir}/#{sub}" do
        recursive true
      end
    end

    template config_file do
      cookbook new_resource.template_cookbook
      source service_template_source
      variables(
        service_template_vars
      )
      action :create
    end
  end

  def manage_nodeman_config_file
    return if node['enroll']['enrolled']

    create_node_mgmt_config_files
  end

  # Directory layout: partial installs live under chef_tools_dir_path, full installs under hab.
  def node_mgmt_paths
    hab_root = platform?('windows') ? 'c:/hab' : '/hab'
    pkg = new_resource.nodeman_pkg
    partial = new_resource.enroll_type == 'partial'
    base_dir = partial ? "#{new_resource.chef_tools_dir_path}/#{pkg}" : "#{hab_root}/svc/#{pkg}"
    config_dir = partial ? "#{base_dir}/config" : "#{hab_root}/user/#{pkg}/config"
    data_dir = "#{base_dir}/data"
    {
      config_dir: config_dir,
      data_dir: data_dir,
      log_dir: "#{base_dir}/logs",
      user_toml: "#{config_dir}/user.toml",
      agent_key: "#{data_dir}/node-management-agent-key.pem",
      ca_cert: "#{data_dir}/ca-cert.pem",
      node_guid: "#{data_dir}/node_guid",
      nodman_config: "#{config_dir}/config.yaml",
    }
  end

  def create_node_mgmt_config_files
    paths = node_mgmt_paths
    is_secure = new_resource.chef_platform_url.start_with?('https')
    ca_cert_path = is_secure ? paths[:ca_cert] : ''

    paths.values_at(:data_dir, :config_dir, :log_dir).each do |dir|
      directory dir do
        recursive true
      end
    end

    if is_secure
      file paths[:ca_cert] do
        content new_resource.root_ca
        action :create
      end
    end

    file paths[:agent_key] do
      content node['enroll']['node_private_cert']
      action :create
    end

    file paths[:node_guid] do
      content node['enroll']['node_id']
      action :create
    end

    create_user_toml(paths, ca_cert_path, is_secure)
    create_nodman_config(paths, ca_cert_path, is_secure) if new_resource.enroll_type == 'partial'
  end

  def create_user_toml(paths, ca_cert_path, is_secure)
    vars = {
      platform_url: new_resource.chef_platform_url,
      node_id: node['enroll']['node_id'],
      log_dir: paths[:log_dir],
      data_dir: paths[:data_dir],
      node_role_link_id: node['enroll']['node_role_link_id'],
      api_port: new_resource.api_port,
      platform_credentials_path: paths[:agent_key],
      insecure: !is_secure,
      ca_cert_path: ca_cert_path,
      hab_builder_url: new_resource.hab_builder_url,
    }
    template paths[:user_toml] do
      cookbook new_resource.template_cookbook
      source 'user.toml.erb'
      variables(vars)
      action :create
    end
  end

  # config.yaml of the partial (non-Habitat) agent; root:wheel on macOS
  def create_nodman_config(paths, ca_cert_path, is_secure)
    vars = {
      platform_url: new_resource.chef_platform_url,
      node_id: node['enroll']['node_id'],
      node_role_link_id: node['enroll']['node_role_link_id'],
      hab_builder_url: new_resource.hab_builder_url,
      api_port: new_resource.api_port,
      data_dir: paths[:data_dir],
      log_dir: paths[:log_dir],
      platform_credentials_path: paths[:agent_key],
      insecure: !is_secure,
      ca_cert_path: ca_cert_path,
    }
    mac = platform?('mac_os_x')
    template paths[:nodman_config] do
      cookbook new_resource.template_cookbook
      source 'nodman_config.yaml_partial.erb'
      variables(vars)
      if mac
        owner 'root'
        group 'wheel'
        mode '0644'
      end
      action :create
    end
  end
end
