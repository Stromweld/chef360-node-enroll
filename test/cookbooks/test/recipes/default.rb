# frozen_string_literal: true

#
# Cookbook:: test
# Recipe:: default
#
# Partial enrollment. Habitat is not preinstalled here: `hab` ships with Chef Infra Client 19.

node_management_enroll 'Enroll Node' do
  chef_platform_url node['enroll']['chef_platform_url']
  enroll_type 'partial'
  api_port node['enroll']['api_port']
  access_key node['enroll']['access_key']
  secret_key node['enroll']['secret_key']
  cohort_id node['enroll']['cohort_id']
  # Runtime-only: a Habitat 2.x builder is required (Chef 360's built-in one serves 1.6 only)
  hab_builder_url ENV['HAB_BUILDER_URL'] unless ENV['HAB_BUILDER_URL'].to_s.empty?
  working_dir_path node['enroll']['working_dir_path']
  hab_auth_token ENV['HAB_AUTH_TOKEN'] unless ENV['HAB_AUTH_TOKEN'].to_s.empty?
end
