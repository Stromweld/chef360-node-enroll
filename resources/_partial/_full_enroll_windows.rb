# frozen_string_literal: true

# Windows: Habitat Supervisor through the Habitat windows service.
action_class do
  private

  def install_hab_full_windows
    create_hab_cert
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
end
