# frozen_string_literal: true

# Unpacking of the downloaded tool archives and their system services (systemd / launchd).
action_class do
  private

  def install_tool(tool_name, is_service, service_name = nil, service_template_vars = nil)
    extract_tool_package(tool_name)

    create_service(service_name, service_template_vars) if is_service
  end

  # Service template variables for a tool binary: systemd gets exec_start, launchd gets
  # binary_path + binary_arguments.
  def tool_service_vars(pkg, run_flag, config_file_path)
    binary = "#{new_resource.chef_tools_dir_path}/#{pkg}/#{pkg}"
    if platform?('mac_os_x')
      { binary_path: binary, binary_arguments: [run_flag, config_file_path] }
    else
      { exec_start: "#{binary} #{run_flag} #{config_file_path}" }
    end
  end

  def extract_tool_package(tool_name)
    dir = "#{new_resource.chef_tools_dir_path}/#{tool_name}/"
    files = ::Dir.glob(::File.join(dir, '*.tar.gz'))
    if files.nil? || files.empty?
      return
    end

    file_name = ::File.basename(files.first)

    # Special handling to revert back the node-management base dir name to new_resource.nodeman_pkg
    # This is required to have the binary and dir name in-sync with FULL enrollment
    new_tool_name = if tool_name == 'chef-node-management-agent'
                      new_resource.nodeman_pkg
                    else
                      tool_name
                    end
    tools_dir = new_resource.chef_tools_dir_path
    tool_dir = "#{tools_dir}/#{new_tool_name}"
    nodeman_pkg = new_resource.nodeman_pkg
    archive_path = "#{tools_dir}/#{tool_name}/#{file_name}"

    archive_file "extract_package_#{tool_name}" do
      path archive_path
      destination tool_dir
      overwrite true
      action :extract
      only_if { ::File.exist?("#{tool_dir}/#{file_name}") }
    end

    ruby_block "rename_agent_binary_#{tool_name}" do
      block { ::FileUtils.mv("#{tool_dir}/chef-node-management-agent", "#{tool_dir}/#{nodeman_pkg}", force: true) }
      only_if { ::File.exist?("#{tool_dir}/chef-node-management-agent") }
    end

    directory "#{tools_dir}/chef-node-management-agent" do
      recursive true
      action :delete
      only_if { ::File.exist?("#{tool_dir}/#{file_name}") }
    end

    # Set permissions if OS is macOS
    file "#{tool_dir}/#{new_tool_name}" do
      owner 'root'
      group 'wheel'
      mode '0755'
      only_if { platform?('mac_os_x') && ::File.exist?("#{tool_dir}/#{new_tool_name}") }
    end

    file "#{new_resource.chef_tools_dir_path}/#{new_tool_name}/#{file_name}" do
      action :delete
    end
  end

  # Linux (systemd) and macOS (launchd)
  def create_service(service_name, service_unit_template_vars)
    if platform?('mac_os_x')
      create_service_mac(service_name, service_unit_template_vars)
    else
      create_service_linux(service_name, service_unit_template_vars)
    end
  end

  # Creates a systemd service unit file for a specified service and starts the service on a Linux system.
  #
  # @param service_name [String] the name of the service to be created and started
  # @param service_unit_template_vars [Hash] a hash of variables to be passed to the service unit template
  #
  # This method performs the following steps:
  # 1. Creates a systemd service unit file at /etc/systemd/system/#{service_name}.service using the specified template and variables.
  # 2. Enables and starts the service using the `service` resource.
  #
  # Note: The method expects the service unit template to be located at 'tool.service.erb'.
  def create_service_linux(service_name, service_unit_template_vars)
    service_unit_template_vars[:tool_name] = service_name
    template "/etc/systemd/system/#{service_name}.service" do
      cookbook new_resource.template_cookbook
      source 'tool.service.erb'
      variables(
        service_unit_template_vars
      )
      action :create
    end

    service service_name do
      action [:enable, :start]
    end
  end

  def create_service_mac(service_name, service_unit_template_vars)
    service_unit_template_vars[:tool_name] = service_name

    current_user_launchagent_dir = '/var/root/Library/LaunchAgent'

    directory current_user_launchagent_dir do
      recursive true
    end

    plist_path = "#{current_user_launchagent_dir}/#{service_name}.plist"

    current_user = ENV['USER']
    home_env = '/var/root'

    unless current_user == 'root'
      home_env = "/Users/#{current_user}"
    end

    service_unit_template_vars[:home_env] = home_env

    template plist_path do
      cookbook new_resource.template_cookbook
      source 'tool.plist.erb'
      variables(
        service_unit_template_vars
      )
      owner 'root'
      group 'wheel'
      mode '0644'
      action :create
    end

    # Kept as `execute`: the launchd resource uses `launchctl load` semantics and requires the plist
    # label to match the resource name, which would change behavior for existing installs.
    execute "load_#{service_name}" do
      command "launchctl bootstrap system #{plist_path}"
      not_if { shell_out('launchctl', 'list').stdout.include?(service_name) }
    end
  end

  def get_node_role_link_id(file_path)
    node_role_link_id = nil

    ::File.foreach(file_path) do |line|
      line.strip!
      next if line.empty? || line.start_with?('#') || line.start_with?('[')

      if line =~ /^node_role_link_id\s*=\s*"(.*?)"/
        node_role_link_id = Regexp.last_match(1)
        break
      end
    end

    node_role_link_id
  end
end
