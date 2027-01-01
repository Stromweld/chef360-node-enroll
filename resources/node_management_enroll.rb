# frozen_string_literal: true

# Enrolls a node into Chef 360 (Linux, macOS, Windows).
#
# Author:: Varun Sharma
# Cookbook:: chef360-node-enroll
# Resource:: node_management_enroll
#
# Copyright:: 2024, Progress Software
#
# One resource for every platform; the platform is dispatched when the action runs (see
# resources/_partial/). Supported: Linux full + partial, macOS partial, Windows full. The
# unsupported combinations (macOS full, Windows partial) raise a clear error in both actions.
provides :node_management_enroll
unified_mode true

use '_partial/_enrollment_api'
use '_partial/_node_mgmt_config'
use '_partial/_certs'
use '_partial/_hab_packages'
use '_partial/_full_enroll'
use '_partial/_full_enroll_linux'
use '_partial/_full_enroll_windows'
use '_partial/_tool_services'
use '_partial/_download_packages'
use '_partial/_partial_enroll'

# Names that end up in paths/idents
pkg_name_regex = /\A[\w.-]+\z/
string_list = { 'must be a list of non-empty strings' => ->(l) { l.all? { |t| t.is_a?(String) && !t.empty? } } }

property :chef_platform_url, String, required: true,
                                     coerce: proc { |v| v.to_s.strip.chomp('/') }
property :enroll_type, String, default: 'full', equal_to: %w(full partial),
                               coerce: proc { |v| v.to_s.downcase }
property :api_port, String, default: '31000', regex: /\A\d{1,5}\z/
property :access_key, String, required: true, sensitive: true, desired_state: false
property :secret_key, String, required: true, sensitive: true, desired_state: false
property :cohort_id, String, required: true
property :hab_builder_url, String, default: 'https://bldr.habitat.sh', regex: %r{\Ahttps?://\S+\z}
property :working_dir_path, String, default: '/tmp'
property :chef_tools_dir_path, String, default: '/etc/chef_platform/tools'
property :upgrade_skills, [true, false], default: false
property :root_ca, String, sensitive: true, desired_state: false
property :ssl_verify_mode, Symbol, equal_to: [:verify_peer, :verify_none], default: :verify_none

# hab_auth_token: only exported (HAB_AUTH_TOKEN) to hab CLI installs against the public Builder
# (https://bldr.habitat.sh); ignored for any other hab_builder_url; never given to the Supervisor.
property :hab_auth_token, String, sensitive: true, desired_state: false
property :agent_origin, String, default: lazy { ENV['AGENT_BLDR_ORIGIN'] || 'chef-platform' }
property :agent_channel, String, default: lazy { ENV['AGENT_BLDR_CHANNEL'] || 'stable' }
property :upgrade_supervisor, [true, false], default: true

# Properties that replace the former node['enroll'][...] attributes (same names and defaults; the
# attributes/ directory was removed in 2.0). NOTE: `cookbook_name` could not be kept as a property
# name: Chef::Resource#cookbook_name is an internal accessor that the resource builder overwrites
# with the calling cookbook's name. The former node['enroll']['cookbook_name'] is therefore
# `template_cookbook` (the cookbook that ships this cookbook's templates).
property :node_role_id, String, default: '633daf9a-7aa8-4851-9b7d-88b12be9a87b'
property :tools, Array, default: %w(chef-gohai courier-client inspec_interpreter node-management-agent restart-interpreter shell-interpreter chef-client-interpreter),
                        callbacks: string_list
property :interpreters, Array, default: %w(shell-interpreter inspec-interpreter restart-interpreter chef-client-interpreter),
                               callbacks: string_list
property :nodeman_pkg, String, default: 'node-management-agent', regex: pkg_name_regex
property :runner_pkg, String, default: 'courier-runner', regex: pkg_name_regex
property :gohai_pkg, String, default: 'chef-gohai', regex: pkg_name_regex
property :template_cookbook, String, default: 'chef360-node-enroll', regex: pkg_name_regex
property :node_guid_file, String, default: lazy {
  if platform?('windows')
    "c:\\hab\\svc\\#{nodeman_pkg}\\data\\node_guid"
  else
    "/hab/svc/#{nodeman_pkg}/data/node_guid"
  end
}

default_action :enroll

# Enrolls the node unless it is already enrolled (upgrade_skills applies to partial enrollment).
action :enroll do
  assert_enroll_supported
  register_node

  if new_resource.enroll_type == 'full'
    if node['enroll']['enrolled']
      new_resource.updated_by_last_action(false)
    else
      converge_by('Enrolling_Node') { enroll_node_full }
    end
  else
    handle_partial_enroll
  end
end

# Marks the node as not enrolled and runs the enroll flow again (full or partial, per enroll_type).
# Credentials cached by an earlier run are reused; otherwise the node is registered first.
action :reenroll do
  assert_enroll_supported
  ensure_node_credentials
  node.default['enroll']['enrolled'] = false

  converge_by('Re-enrolling_Node') do
    if new_resource.enroll_type == 'full'
      enroll_node_full
    else
      enroll_node_partial
    end
  end
end

action_class do
  private

  # :linux, :mac or :windows (raises for anything else)
  def enroll_platform
    if platform?('windows')
      :windows
    elsif platform?('mac_os_x')
      :mac
    elsif node['os'] == 'linux'
      :linux
    else
      raise "node_management_enroll is not supported on #{node['platform']}"
    end
  end

  # Raises, before anything is contacted, for the unsupported platform/enroll_type combinations.
  def assert_enroll_supported
    case enroll_platform
    when :mac
      if new_resource.enroll_type == 'full'
        Chef::Log.error('Full enrollment on MacOS is not supported')
        raise 'Full enrollment on MacOS is not supported'
      end
    when :windows
      if new_resource.enroll_type == 'partial'
        Chef::Log.error('Partial enrollment on Windows is not yet supported')
        raise 'Partial enrollment on Windows is not yet supported'
      end
    end
  end
end
