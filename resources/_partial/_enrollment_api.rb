# frozen_string_literal: true

# Enrollment state + Chef 360 credentials. All platforms.
action_class do
  include NodeManagementHelpers::Credentials

  private

  # Sets node['enroll']['enrolled'] from the node_guid file and, for a node that is not enrolled
  # yet, makes sure its credentials are available (see ensure_node_credentials).
  def register_node
    guid_file = enrolled_guid_file
    node.default['enroll']['enrolled'] = ::File.exist?(guid_file)

    if node['enroll']['enrolled']
      node.default['enroll']['node_id'] = ::File.read(guid_file).chomp
    else
      Chef::Log.info('Node is not enrolled, enrolling...')
      ensure_node_credentials
    end
  end

  # node_guid file that marks the node as enrolled (partial installs keep it under chef_tools_dir_path)
  def enrolled_guid_file
    return new_resource.node_guid_file unless new_resource.enroll_type == 'partial'

    sep = platform?('windows') ? '\\' : '/'
    [new_resource.chef_tools_dir_path, new_resource.nodeman_pkg, 'data', 'node_guid'].join(sep)
  end

  # Reuses the credentials cached by an earlier run; otherwise registers the node with Chef 360 and
  # caches them. The credentials are handed to the config/file resources through node.default['enroll'].
  def ensure_node_credentials
    if node_registered?
      Chef::Log.info('Node is already registered')
      creds = read_node_credentials
    else
      Chef::Log.info('Node is not registered. Obtaining node credentials...')
      creds = obtain_node_credentials(new_resource.ssl_verify_mode, new_resource.root_ca)
      create_node_credential_files(*creds)
    end
    node_id, node_role_link_id, node_private_cert, node_public_cert = creds
    Chef::Log.debug("Node ID: #{node_id}")
    Chef::Log.debug("Node Role Link ID: #{node_role_link_id}")

    node.default['enroll']['node_id'] = node_id
    node.default['enroll']['node_role_link_id'] = node_role_link_id
    node.default['enroll']['node_private_cert'] = node_private_cert
    node.default['enroll']['node_public_cert'] = node_public_cert
  end

  def credentials_dir
    ::File.join(Chef::Config[:file_cache_path], 'chef360_node_credentials')
  end

  def credential_file_names
    {
      node_id: 'node_id.txt',
      node_role_link_id: 'node_role_link_id.txt',
      node_private_cert: 'node_private_cert.pem',
      node_public_cert: 'node_public_cert.pem',
    }
  end

  # Writes the credentials into the Chef cache (private key 0600; Windows gets no mode and CRLF).
  def create_node_credential_files(node_id, node_role_link_id, node_private_cert, node_public_cert)
    windows = platform?('windows')
    dir = credentials_dir

    directory dir do
      recursive true
      mode '0755' unless windows
      action :create
    end

    files = {
      'node_id.txt' => [node_id, '0644', true],
      'node_role_link_id.txt' => [node_role_link_id, '0644', true],
      'node_private_cert.pem' => [node_private_cert, '0600', true],
      'node_public_cert.pem' => [node_public_cert, '0644', false],
    }
    files.each do |name, (value, file_mode, secret)|
      file ::File.join(dir, name) do
        content windows ? value.gsub(/\r?\n/, "\r\n") : value
        mode file_mode unless windows
        sensitive secret
        action :create
      end
    end

    Chef::Log.info("Node credential files created in: #{dir}")
  end

  # True when every credential file is present in the Chef cache
  def node_registered?
    unless ::File.directory?(credentials_dir)
      Chef::Log.info("Credentials directory not found at: #{credentials_dir}")
      return false
    end

    missing = credential_file_names.values.map { |name| ::File.join(credentials_dir, name) }.reject { |f| ::File.exist?(f) }
    if missing.empty?
      Chef::Log.info("Node registration credential files found in: #{credentials_dir}")
    else
      Chef::Log.info("Node registration incomplete. Missing files: #{missing.join(', ')}")
    end
    missing.empty?
  end

  # [node_id, node_role_link_id, node_private_cert, node_public_cert] from the cached files
  # (nil for a missing file, all nil without the directory)
  def read_node_credentials
    unless ::File.directory?(credentials_dir)
      Chef::Log.warn("Credentials directory not found at: #{credentials_dir}")
      return [nil, nil, nil, nil]
    end

    paths = credential_file_names.transform_values { |name| ::File.join(credentials_dir, name) }
    missing = paths.values.reject { |f| ::File.exist?(f) }
    Chef::Log.warn("Some credential files are missing: #{missing.join(', ')}") unless missing.empty?

    paths.values.map { |f| ::File.exist?(f) ? ::File.read(f).strip : nil }
  end
end
