# frozen_string_literal: true

action_class do
  def install_hab_full
    HabHelpers.reset_installed_major!
    # hab ships with Chef Infra Client 19; fail early with a clear message when it is absent
    HabHelpers.require_hab!
    install_and_configure_hab
  end

  def install_node_mgmt_full
    with_hab_env do
      install_node_agent_package

      manage_nodeman_config_file

      load_node_agent_service
    end
  end

  def install_and_configure_hab
    create_hab_cert

    sup_upgraded = false
    with_hab_env do
      install_hab_runtime_pkg('cacerts')
      sup_upgraded = install_hab_supervisor_pkgs
    end

    # CA certs: `chef_client_hab_ca_cert` (Chef 19.1+) is intentionally NOT used. It appends the
    # certificate to the cacerts package that the running chef-client's own hab package depends on
    # (and needs chef-client to run from /hab/pkgs/chef/chef-infra-client), i.e. it would modify
    # Chef's own trust bundle instead of the Habitat Supervisor's. Here the Chef 360 root CA is
    # written to hab's SSL cache (create_hab_cert) and the Supervisor is pointed at the
    # core/cacerts bundle installed below via SSL_CERT_FILE, so we keep that approach.
    # Kept as shell-out: `hab pkg path` is the authoritative resolver for the latest installed cacerts
    ca_cert_pkg_path = shell_out(HabHelpers.require_hab!, 'pkg', 'path', 'core/cacerts').stdout
    ssl_cert_file = "#{ca_cert_pkg_path.chomp}/ssl/cert.pem"
    unit_path = '/etc/systemd/system/hab-sup.service'
    unit_existed = ::File.exist?(unit_path)

    execute 'hab-sup-systemd-daemon-reload' do
      command 'systemctl daemon-reload'
      action :nothing
    end

    unit = template unit_path do
      cookbook new_resource.template_cookbook
      source 'hab-sup.service.erb'
      variables(
        ssl_cert_file: lazy { ssl_cert_file },
        hab_builder_url: new_resource.hab_builder_url,
        hab_bin: HabHelpers.unit_hab_bin
      )
      notifies :run, 'execute[hab-sup-systemd-daemon-reload]', :immediately
    end

    declare_wait_for_hab_sup

    # Enable and start are separate resources: Chef fires :immediately notifications after
    # each action of a multi-action resource, which would run the wait before the start.
    service 'hab-sup' do
      action :enable
    end

    service 'start_hab_sup' do
      service_name 'hab-sup'
      action :start
      notifies :run, 'ruby_block[wait_till_hab_sup_is_up]', :immediately
    end

    # Restart a pre-existing Supervisor when its unit changed or it was upgraded
    return unless unit_existed && (sup_upgraded || unit.updated_by_last_action?)

    service 'restart_hab_sup' do
      service_name 'hab-sup'
      action :restart
      notifies :run, 'ruby_block[wait_till_hab_sup_is_up]', :immediately
    end
  end
end
