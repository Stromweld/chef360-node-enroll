# frozen_string_literal: true

# Habitat package/service helpers shared by the Linux and Windows full enrollment.
action_class do
  private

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
end
