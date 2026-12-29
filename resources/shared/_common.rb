# frozen_string_literal: true

property :chef_platform_url, String, required: true
property :enroll_type, String, default: 'full'
property :api_port, String, default: '31000'
property :access_key, String, required: true, sensitive: true
property :secret_key, String, required: true, sensitive: true
property :cohort_id, String, required: true
property :hab_builder_url, String, default: 'https://bldr.habitat.sh'
property :working_dir_path, String, default: '/tmp'
property :chef_tools_dir_path, String, default: '/etc/chef_platform/tools'
property :upgrade_skills, [true, false], default: false
property :root_ca, String, sensitive: true
property :ssl_verify_mode, Symbol, equal_to: [:verify_peer, :verify_none], default: :verify_none
# Optional properties added in 1.x (behavior-preserving defaults)
# hab_auth_token: only exported (HAB_AUTH_TOKEN) to hab CLI installs against the public Builder
# (https://bldr.habitat.sh); ignored for any other hab_builder_url; never given to the Supervisor.
property :hab_auth_token, String, sensitive: true
property :agent_origin, String, default: lazy { ENV['AGENT_BLDR_ORIGIN'] || 'chef-platform' }
property :agent_channel, String, default: lazy { ENV['AGENT_BLDR_CHANNEL'] || 'stable' }
property :upgrade_supervisor, [true, false], default: true
# Properties that replace the former node['enroll'][...] attributes (same names and defaults; the
# attributes/ directory was removed in 2.0). NOTE: `cookbook_name` could not be kept as a property
# name: Chef::Resource#cookbook_name is an internal accessor that the resource builder overwrites
# with the calling cookbook's name. The former node['enroll']['cookbook_name'] is therefore
# `template_cookbook` (the cookbook that ships this cookbook's templates).
property :node_role_id, String, default: '633daf9a-7aa8-4851-9b7d-88b12be9a87b'
property :tools, Array, default: %w(chef-gohai courier-client inspec_interpreter node-management-agent restart-interpreter shell-interpreter chef-client-interpreter)
property :interpreters, Array, default: %w(shell-interpreter inspec-interpreter restart-interpreter chef-client-interpreter)
property :nodeman_pkg, String, default: 'node-management-agent'
property :runner_pkg, String, default: 'courier-runner'
property :gohai_pkg, String, default: 'chef-gohai'
property :template_cookbook, String, default: 'chef360-node-enroll'
property :node_guid_file, String, default: lazy {
  if platform?('windows')
    "c:\\hab\\svc\\#{nodeman_pkg}\\data\\node_guid"
  else
    "/hab/svc/#{nodeman_pkg}/data/node_guid"
  end
}

action_class do
  include NodeManagementHelpers::Credentials

  def register_node
    # Check if node is already enrolled
    node_guid_file = new_resource.node_guid_file

    if new_resource.enroll_type == 'partial'
      node_guid_file = if platform?('windows')
                         "#{new_resource.chef_tools_dir_path}\\#{new_resource.nodeman_pkg}\\data\\node_guid"
                       else
                         "#{new_resource.chef_tools_dir_path}/#{new_resource.nodeman_pkg}/data/node_guid"
                       end
    end

    node.default['enroll']['enrolled'] = ::File.exist?(node_guid_file)

    if node['enroll']['enrolled']
      node_uuid = ::File.read(node_guid_file).chomp
      node.default['enroll']['node_id'] = node_uuid
    else
      Chef::Log.info('Node is not enrolled, enrolling...')
      if isNodeRegistered
        Chef::Log.info('Node is already registered')
        node_id, node_role_link_id, node_private_cert, node_public_cert = get_node_credentials
        Chef::Log.info('Node ID: ' + node_id)
        Chef::Log.info('Node Role Link ID: ' + node_role_link_id)
        Chef::Log.info('Node Private Cert: ' + node_private_cert)
        Chef::Log.info('Node Public Cert: ' + node_public_cert)

        # Store the local credentials in node attributes
        node.default['enroll']['node_id'] = node_id
        node.default['enroll']['node_role_link_id'] = node_role_link_id
        node.default['enroll']['node_private_cert'] = node_private_cert
        node.default['enroll']['node_public_cert'] = node_public_cert
      else
        Chef::Log.info('Node is not registered.Obtaining node credentials...')

        node_id, node_role_link_id, node_private_cert, node_public_cert = obtain_node_credentials(new_resource.ssl_verify_mode)
        Chef::Log.info('Node ID: ' + node_id)
        Chef::Log.info('Node Role Link ID: ' + node_role_link_id)
        Chef::Log.info('Node Private Cert: ' + node_private_cert)
        Chef::Log.info('Node Public Cert: ' + node_public_cert)

        # Store the local credentials in node attributes
        node.default['enroll']['node_id'] = node_id
        node.default['enroll']['node_role_link_id'] = node_role_link_id
        node.default['enroll']['node_private_cert'] = node_private_cert
        node.default['enroll']['node_public_cert'] = node_public_cert
        create_node_credential_files(node_id, node_role_link_id, node_private_cert, node_public_cert)
      end
    end
  end

  # Handles both Linux and Windows
  def create_tool_config_file(tool_name, service_template_source, service_template_vars, config_file_name)
    config_dir_loc = "#{new_resource.chef_tools_dir_path}/#{tool_name}/config"
    log_dir_loc = "#{new_resource.chef_tools_dir_path}/#{tool_name}/logs"
    if platform?('windows')
    end
    data_dir_loc = "#{new_resource.chef_tools_dir_path}/#{tool_name}/data"
    config_file = "#{config_dir_loc}/#{config_file_name}"

    config_dirs = [data_dir_loc, config_dir_loc, log_dir_loc]
    config_dirs.each do |dir|
      directory dir do
        recursive true
      end
    end

    template config_file.to_s do
      cookbook new_resource.template_cookbook
      source service_template_source
      variables(
        service_template_vars
      )
      action :create
    end
  end

  def manage_nodeman_config_file
    unless node['enroll']['enrolled']
      define_node_mgmt_config_dirs
      create_node_mgmt_config_files
    end
  end

  def create_node_mgmt_config_files
    define_node_mgmt_config_dirs

    local_config_dir_loc = @config_dir_loc
    local_data_dir_loc = @data_dir_loc
    local_log_dir_loc = @log_dir_loc
    local_user_toml = @user_toml
    local_agent_key_path = @agent_key
    local_ca_cert_path = @ca_cert
    local_node_guid = @node_guid
    local_nodman_config = @nodman_config

    is_secure = new_resource.chef_platform_url.start_with?('https')

    config_template_source = new_resource.enroll_type == 'partial' ? 'nodman_config.yaml_partial.erb' : 'nodman_config.yaml_full.erb'

    config_dirs = [local_data_dir_loc, local_config_dir_loc, local_log_dir_loc]
    config_dirs.each do |dir|
      directory dir do
        recursive true
      end
    end

    if is_secure
      file local_ca_cert_path.to_s do
        content new_resource.root_ca
        action :create
      end
    else
      local_ca_cert_path = ''
    end

    file local_agent_key_path.to_s do
      content node['enroll']['node_private_cert']
      action :create
    end

    file local_node_guid.to_s do
      content node['enroll']['node_id']
      action :create
    end

    template local_user_toml.to_s do
      cookbook new_resource.template_cookbook
      source 'user.toml.erb'
      variables(
        platform_url: new_resource.chef_platform_url,
        node_id: node['enroll']['node_id'],
        log_dir: local_log_dir_loc,
        data_dir: local_data_dir_loc,
        node_role_link_id: node['enroll']['node_role_link_id'],
        api_port: new_resource.api_port,
        platform_credentials_path: local_agent_key_path,
        insecure: !is_secure,
        ca_cert_path: local_ca_cert_path,
        hab_builder_url: new_resource.hab_builder_url
      )
      action :create
    end

    if new_resource.enroll_type == 'partial'
      if platform?('mac_os_x')
        template local_nodman_config.to_s do
          cookbook new_resource.template_cookbook
          source config_template_source
          variables(
            platform_url: new_resource.chef_platform_url,
            node_id: node['enroll']['node_id'],
            node_role_link_id: node['enroll']['node_role_link_id'],
            hab_builder_url: new_resource.hab_builder_url,
            api_port: new_resource.api_port,
            data_dir: local_data_dir_loc,
            log_dir: local_log_dir_loc,
            platform_credentials_path: local_agent_key_path.to_s,
            insecure: !is_secure,
            ca_cert_path: local_ca_cert_path
          )
          owner 'root'
          group 'wheel'
          mode '0644'
          action :create
        end
      else
        template local_nodman_config.to_s do
          cookbook new_resource.template_cookbook
          source config_template_source
          variables(
            platform_url: new_resource.chef_platform_url,
            node_id: node['enroll']['node_id'],
            node_role_link_id: node['enroll']['node_role_link_id'],
            hab_builder_url: new_resource.hab_builder_url,
            api_port: new_resource.api_port,
            data_dir: local_data_dir_loc,
            log_dir: local_log_dir_loc,
            platform_credentials_path: local_agent_key_path.to_s,
            insecure: !is_secure,
            ca_cert_path: local_ca_cert_path
          )
          action :create
        end
      end
    end
  end

  def define_node_mgmt_config_dirs
    _base_path = platform?('windows') ? 'c:/hab' : '/hab'
    user_config_path = platform?('windows') ? 'c:/hab/user' : '/hab/user'
    svc_path = platform?('windows') ? 'c:/hab/svc' : '/hab/svc'

    base_dir = if new_resource.enroll_type == 'partial'
                 "#{new_resource.chef_tools_dir_path}/#{new_resource.nodeman_pkg}"
               else
                 "#{svc_path}/#{new_resource.nodeman_pkg}"
               end

    @config_dir_loc = if new_resource.enroll_type == 'partial'
                        "#{base_dir}/config"
                      else
                        "#{user_config_path}/#{new_resource.nodeman_pkg}/config"
                      end

    @data_dir_loc = "#{base_dir}/data"
    @log_dir_loc = "#{base_dir}/logs"
    @user_toml = "#{@config_dir_loc}/user.toml"
    @agent_key = "#{@data_dir_loc}/node-management-agent-key.pem"
    @ca_cert = "#{@data_dir_loc}/ca-cert.pem"
    @node_guid = "#{@data_dir_loc}/node_guid"
    @nodman_config = "#{@config_dir_loc}/config.yaml"
  end

  # ---- Habitat helpers (shared by Linux and Windows full enrollment) ----

  # Runs the block with the process environment `hab` needs (habitat_package/habitat_service
  # do not support the `environment` property) and restores the previous values afterwards.
  # The token (hab_auth_token) is passed via HAB_AUTH_TOKEN, never on the hab command line, and
  # ONLY when hab_builder_url is the public Builder (bldr.habitat.sh); on-prem/other builders never
  # receive it. The Supervisor never gets the token. This relies on unified_mode: resources
  # declared in the block converge immediately, inside the block.
  def with_hab_env(&block)
    if new_resource.hab_auth_token && !HabHelpers.public_builder?(new_resource.hab_builder_url)
      Chef::Log.info('hab_auth_token is set but hab_builder_url is not the public Builder; the token is ignored')
    end
    HabHelpers.with_env(new_resource.hab_builder_url, new_resource.hab_auth_token, &block)
  end

  # Installs (or upgrades) a Habitat runtime package (hab-sup, hab-launcher, windows-service from
  # the chef origin; cacerts from core), always from the `base` channel (Habitat 2.x).
  # Returns the habitat_package resource.
  def install_hab_runtime_pkg(pkg, pkg_action = :install)
    builder = new_resource.hab_builder_url
    habitat_package HabHelpers.pkg_ident(pkg) do
      bldr_url builder
      channel HabHelpers.channel(pkg)
      action pkg_action
    end
  end

  # Installs hab-sup and hab-launcher (chef origin, base channel). With upgrade_supervisor
  # (default) :upgrade also upgrades when a newer release exists. Returns true if an
  # already-present Supervisor/Launcher was changed (so the caller restarts the Supervisor).
  def install_hab_supervisor_pkgs
    pkg_action = HabHelpers.supervisor_action(new_resource.upgrade_supervisor)
    upgraded = false
    %w(hab-sup hab-launcher).each do |pkg|
      preinstalled = HabHelpers.pkg_installed?(HabHelpers.origin(pkg), pkg)
      res = install_hab_runtime_pkg(pkg, pkg_action)
      upgraded ||= preinstalled && res.updated_by_last_action?
    end
    upgraded
  end

  # Declared before the service so that service notifications can resolve it.
  def declare_wait_for_hab_sup
    ruby_block 'wait_till_hab_sup_is_up' do
      block { HabHelpers.wait_for_sup(timeout: 300) }
      action :nothing
    end
  end

  def node_agent_ident
    "#{new_resource.agent_origin}/#{new_resource.nodeman_pkg}"
  end

  def install_node_agent_package
    builder = new_resource.hab_builder_url
    agent_chan_name = new_resource.agent_channel
    # Install first (load does not reliably pick packages from non-stable channels)
    habitat_package node_agent_ident do
      bldr_url builder
      channel agent_chan_name
      action :install
    end
  end

  def load_node_agent_service
    builder = new_resource.hab_builder_url
    agent_chan_name = new_resource.agent_channel
    ident = node_agent_ident
    # The Supervisor reports bldr_url with a trailing slash; match it so habitat_service
    # does not see a change (and re-run `hab svc load`) on every converge.
    svc_builder = "#{builder.to_s.chomp('/')}/"
    habitat_service ident do
      bldr_url svc_builder
      channel agent_chan_name
      action :load
    end

    # `hab svc load` returns before the Supervisor registers the service; :start fails if
    # it runs in that window ("No service named ... is loaded"), so wait until it is listed.
    ruby_block "wait_till_#{ident}_is_loaded" do
      block { HabHelpers.wait_for_svc_loaded(ident, timeout: 120) }
      not_if { HabHelpers.svc_loaded?(ident) }
    end

    habitat_service ident do
      action :start
    end
  end

  def create_hab_cert
    is_secure = new_resource.chef_platform_url.start_with?('https')

    unless is_secure
      return
    end

    hab_ssl_dir_path = '/hab/cache/ssl'
    if platform?('windows')
      hab_ssl_dir_path = 'C:\\hab\\cache\\ssl'
    end

    directory hab_ssl_dir_path do
      recursive true
    end

    hab_root_ca_file_name = 'root_ca.pem'
    if platform?('windows')
      file "#{hab_ssl_dir_path}\\#{hab_root_ca_file_name}" do
        content new_resource.root_ca
        action :create
      end
    else
      file "#{hab_ssl_dir_path}/#{hab_root_ca_file_name}" do
        content new_resource.root_ca
        action :create
      end
    end
  end

  # Create credential files in Chef cache location after obtaining credentials
  def create_node_credential_files(node_id, node_role_link_id, node_private_cert, node_public_cert)
    # Get the Chef cache location
    cache_dir = Chef::Config[:file_cache_path]
    credentials_dir = ::File.join(cache_dir, 'chef360_node_credentials')

    # Create the directory if it doesn't exist
    directory credentials_dir do
      recursive true
      # Use generic permissions that work on both platforms
      mode platform?('windows') ? nil : '0755'
      action :create
    end

    # Define all credentials
    credentials = [
      {
        name: 'node_id.txt',
        content: node_id,
        mode: platform?('windows') ? nil : '0644',
        sensitive: true,
      },
      {
        name: 'node_role_link_id.txt',
        content: node_role_link_id,
        mode: platform?('windows') ? nil : '0644',
        sensitive: true,
      },
      {
        name: 'node_private_cert.pem',
        content: node_private_cert,
        mode: platform?('windows') ? nil : '0600',
        sensitive: true,
      },
      {
        name: 'node_public_cert.pem',
        content: node_public_cert,
        mode: platform?('windows') ? nil : '0644',
        sensitive: false,
      },
    ]

    # Create all credential files
    credentials.each do |cred|
      file_path = ::File.join(credentials_dir, cred[:name])

      file file_path do
        # Handle line endings appropriately for the platform
        content platform?('windows') ? cred[:content].gsub(/\r?\n/, "\r\n") : cred[:content]
        # Only set mode for non-Windows platforms
        mode cred[:mode]
        sensitive cred[:sensitive]
        action :create
      end
    end

    # Log the location where files were created
    Chef::Log.info("Node credential files created in: #{credentials_dir}")
  end

  # Check if the node is already registered based on presence of credential files
  def isNodeRegistered
    # Get the Chef cache location
    cache_dir = Chef::Config[:file_cache_path]
    credentials_dir = ::File.join(cache_dir, 'chef360_node_credentials')

    # First check if credentials directory exists
    unless ::File.directory?(credentials_dir)
      Chef::Log.info("Credentials directory not found at: #{credentials_dir}")
      return false
    end

    # List of required credential files
    required_files = [
      ::File.join(credentials_dir, 'node_id.txt'),
      ::File.join(credentials_dir, 'node_role_link_id.txt'),
      ::File.join(credentials_dir, 'node_private_cert.pem'),
      ::File.join(credentials_dir, 'node_public_cert.pem'),
    ]

    # Check if all required files exist
    all_files_exist = required_files.all? { |file| ::File.exist?(file) }

    if all_files_exist
      Chef::Log.info("Node registration credential files found in: #{credentials_dir}")
    else
      missing_files = required_files.reject { |file| ::File.exist?(file) }
      Chef::Log.info("Node registration incomplete. Missing files: #{missing_files.join(', ')}")
    end

    all_files_exist
  end

  # Retrieve node credentials from the stored credential files
  def get_node_credentials
    # Get the Chef cache location
    cache_dir = Chef::Config[:file_cache_path]
    credentials_dir = ::File.join(cache_dir, 'chef360_node_credentials')

    # Define credential files to read
    credential_files = {
      node_id: ::File.join(credentials_dir, 'node_id.txt'),
      node_role_link_id: ::File.join(credentials_dir, 'node_role_link_id.txt'),
      node_private_cert: ::File.join(credentials_dir, 'node_private_cert.pem'),
      node_public_cert: ::File.join(credentials_dir, 'node_public_cert.pem'),
    }

    # Check if credentials directory exists
    unless ::File.directory?(credentials_dir)
      Chef::Log.warn("Credentials directory not found at: #{credentials_dir}")
      return nil, nil, nil, nil
    end

    # Read each credential file if it exists
    credentials = {}
    missing_files = []

    credential_files.each do |cred_type, file_path|
      if ::File.exist?(file_path)
        # Handle Windows line endings if present
        content = ::File.read(file_path)
        credentials[cred_type] = content.strip
      else
        missing_files << file_path
        credentials[cred_type] = nil
      end
    end

    # Log warning if any files are missing
    unless missing_files.empty?
      Chef::Log.warn("Some credential files are missing: #{missing_files.join(', ')}")
    end

    # Return the credentials in the same order as they're stored
    [credentials[:node_id],
     credentials[:node_role_link_id],
     credentials[:node_private_cert],
     credentials[:node_public_cert]]
  end
end
