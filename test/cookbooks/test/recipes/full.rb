# frozen_string_literal: true

#
# Cookbook:: test
# Recipe:: full
#
# Full enrollment (Habitat supervised node-management-agent). Nothing is preinstalled:
# `hab` ships with Chef Infra Client 19; the cookbook installs chef/hab-sup and chef/hab-launcher.

node_management_enroll 'Enroll Node (full)' do
  chef_platform_url node['enroll']['chef_platform_url']
  enroll_type 'full'
  # Touch /tmp/kitchen_reenroll in the instance to exercise the :reenroll path (idempotency of hab steps)
  action ::File.exist?('/tmp/kitchen_reenroll') ? :reenroll : :enroll
  api_port node['enroll']['api_port']
  access_key node['enroll']['access_key']
  secret_key node['enroll']['secret_key']
  cohort_id node['enroll']['cohort_id']
  # Runtime-only values from the environment (never stored in files)
  hab_builder_url ENV['HAB_BUILDER_URL'] unless ENV['HAB_BUILDER_URL'].to_s.empty?
  working_dir_path node['enroll']['working_dir_path']
  hab_auth_token ENV['HAB_AUTH_TOKEN'] unless ENV['HAB_AUTH_TOKEN'].to_s.empty?
end
