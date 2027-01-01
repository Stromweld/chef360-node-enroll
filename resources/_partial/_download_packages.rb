# frozen_string_literal: true

action_class do
  private

  def download_tool_packages
    new_resource.tools.each do |tool|
      new_tool_name = get_new_tool_name(tool)
      new_tool_name = new_tool_name == "chef-#{new_resource.nodeman_pkg}" ? new_resource.nodeman_pkg : new_tool_name

      tool_dir_path = "#{new_resource.chef_tools_dir_path}/#{new_tool_name}"
      if platform?('windows')
        tool_dir_path = "#{new_resource.chef_tools_dir_path}\\#{new_tool_name}"
      end
      directory tool_dir_path do
        recursive true
      end

      # Idempotency: an installed tool is only touched when upgrade_skills is true and a newer
      # version exists. Otherwise the server is not even contacted and no resource changes.
      # (unified_mode: each resource below runs as soon as it is declared, so the
      # remote_file/file resources complete before the next loop iteration; the version lookup is
      # plain Ruby executed at that same converge point and never declares resources.)
      if is_tool_installed(tool)
        next unless new_resource.upgrade_skills

        Chef::Log.info("#{tool} is already installed checking if higher version is available")
        handle_installed_tool(tool, get_tool_latest_version(tool))
      else
        # First time install. Download the package
        download_tool_pkg(tool, get_tool_latest_version(tool))
      end
    end
  end

  def handle_installed_tool(tool, tool_latest_version)
    tool_current_version = get_tool_current_version(tool)
    tool_latest_version_number = tool_latest_version.sub(/^v/, '')
    tool_current_version_number = tool_current_version.sub(/^v/, '')
    is_latest_greater = tool_current_version_number.nil? || tool_current_version_number.empty? || Gem::Version.new(tool_latest_version_number) > Gem::Version.new(tool_current_version_number)
    if is_latest_greater && new_resource.upgrade_skills
      # download the latest
      Chef::Log.info("tool: #{tool} higher version (#{tool_latest_version}) is available...downloading")
      download_tool_pkg(tool, tool_latest_version)
    end
  end

  # Downloads the package and records the version it came from. current_version is written only
  # here, so it always reflects what was actually downloaded (never a version that was merely seen).
  def download_tool_pkg(tool, tool_latest_version)
    tool_file_name = get_tool_pkg_name(tool, tool_latest_version)
    tool_dir_name = get_new_tool_name(tool) == "chef-#{new_resource.nodeman_pkg}" ? new_resource.nodeman_pkg : get_new_tool_name(tool)
    tool_pkg_file_path = "#{new_resource.chef_tools_dir_path}/#{tool_dir_name}/#{tool_file_name}"
    if platform?('windows')
      tool_pkg_file_path = "#{new_resource.chef_tools_dir_path}\\#{tool_dir_name}\\#{tool_file_name}"
    end

    remote_file tool_pkg_file_path do
      source "#{new_resource.chef_platform_url}:#{new_resource.api_port}/platform/bundledtools/v1/static/downloads/#{tool}/#{tool_file_name}"
      ssl_verify_mode new_resource.ssl_verify_mode
      action :create
    end

    current_version_dir = tool_dir_name
    current_version_path = "#{new_resource.chef_tools_dir_path}/#{current_version_dir}/current_version"
    if platform?('windows')
      current_version_path = "#{new_resource.chef_tools_dir_path}\\#{current_version_dir}\\current_version"
    end
    file current_version_path do
      content tool_latest_version
      action :create
    end
  end

  # Reads the version string served by the platform, in memory (no temp file, no resource).
  def get_tool_latest_version(tool)
    url = "#{new_resource.chef_platform_url}:#{new_resource.api_port}/platform/bundledtools/v1/static/downloads/#{tool}/latest"
    latest_version = HTTPHelper.get_text(url, new_resource.ssl_verify_mode, new_resource.root_ca).strip
    raise "Could not determine the latest version of #{tool} from #{url}" if latest_version.empty?

    latest_version
  end

  def get_tool_current_version(tool)
    new_tool_name = get_new_tool_name(tool)
    new_tool_name = new_tool_name == "chef-#{new_resource.nodeman_pkg}" ? new_resource.nodeman_pkg : new_tool_name
    tool_dir_path = "#{new_resource.chef_tools_dir_path}/#{new_tool_name}"
    current_version_file_path = "#{tool_dir_path}/current_version"
    if platform?('windows')
      current_version_file_path = "#{tool_dir_path}\\current_version"
    end
    ::File.exist?(current_version_file_path) ? ::File.read(current_version_file_path).chomp : ''
  end

  def get_new_tool_name(tool_name)
    # Construct the file name as the tgz file name is not same as tool name mentioned in the URL
    case tool_name
    when 'courier-client'
      new_resource.runner_pkg
    when 'inspec_interpreter'
      'inspec-interpreter'
    when new_resource.nodeman_pkg
      "chef-#{new_resource.nodeman_pkg}"
    else
      tool_name
    end
  end

  def get_tool_pkg_name(tool, latest_version)
    os = node['kernel']['os']
    machine = node['kernel']['machine']

    # Determine the architecture and raise an error for unsupported architectures
    pkg_arch = if os == 'Darwin' && machine == 'x86_64'
                 'darwin-amd64'
               elsif os == 'Darwin' && machine == 'arm64'
                 'darwin-arm64'
               elsif os == 'GNU/Linux' && (machine == 'x86_64' || machine == 'i386')
                 'linux-amd64'
               elsif os == 'GNU/Linux' && %w(arm64 aarch64).include?(machine)
                 'linux-arm64'
               elsif os == 'Windows' && machine == 'x86_64'
                 'windows-386'
               else
                 raise "Unsupported architecture: #{node['cpu']['architecture']}"
               end
    "#{get_new_tool_name(tool)}-#{latest_version}-#{pkg_arch}.tar.gz"
  end

  def is_tool_installed(tool)
    new_tool_name = get_new_tool_name(tool)
    new_tool_name = new_tool_name == "chef-#{new_resource.nodeman_pkg}" ? new_resource.nodeman_pkg : new_tool_name
    tool_bin_path = "#{new_resource.chef_tools_dir_path}/#{new_tool_name}/#{new_tool_name}"
    if platform?('windows')
      tool_bin_path = "#{new_resource.chef_tools_dir_path}\\#{new_tool_name}\\#{new_tool_name}"
    end
    ::File.exist?(tool_bin_path)
  end
end
