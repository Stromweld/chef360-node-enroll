# frozen_string_literal: true

action_class do
  def install_hab_full
    HabHelpers.reset_installed_major!
    # hab ships with Chef Infra Client 19; fail early with a clear message when it is absent
    HabHelpers.require_hab!
    create_hab_cert
    configure_hab_windows
  end

  def configure_hab_windows
    sup_upgraded = false
    with_hab_env do
      install_hab_runtime_pkg('windows-service')
      sup_upgraded = install_hab_supervisor_pkgs
    end

    declare_wait_for_hab_sup

    windows_service 'Habitat' do
      action :start
      notifies :run, 'ruby_block[wait_till_hab_sup_is_up]', :immediately
    end

    return unless sup_upgraded

    windows_service 'restart_habitat' do
      service_name 'Habitat'
      action :restart
      notifies :run, 'ruby_block[wait_till_hab_sup_is_up]', :immediately
    end
  end

  def install_node_mgmt_full
    with_hab_env do
      install_node_agent_package

      manage_nodeman_config_file

      load_node_agent_service
    end
  end
end
