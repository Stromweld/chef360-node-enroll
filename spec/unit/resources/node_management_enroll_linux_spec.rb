# frozen_string_literal: true

require 'spec_helper'

describe 'node_management_enroll (linux)' do
  before { stub_platform_api }

  let(:token) { EnrollSpecHelpers::TOKEN_VALUE }
  let(:props) { { enroll_type: 'full' } }
  let(:chef_run) { enroll_converge(props: props) }

  context 'credential logging' do
    before do
      stub_hab(bin: '/usr/bin/hab', major: 2)
      stub_role_link_files
    end

    it 'never logs the node private/public cert' do
      logged = []
      %i(debug info warn error fatal).each do |lvl|
        allow(Chef::Log).to receive(lvl) { |msg = nil, &blk| logged << (msg || blk&.call).to_s }
      end
      enroll_converge(props: props)
      expect(logged.join("\n")).not_to match(/Private Cert|Public Cert|\bpriv\b|\bpub\b/)
    end
  end

  context 'full enrollment on Chef 19 (hab 2.x preinstalled)' do
    before do
      stub_hab(bin: '/usr/bin/hab', major: 2)
    end

    it 'does not download or bootstrap hab (it ships with Chef Infra Client 19)' do
      expect(chef_run).not_to create_remote_file('/tmp/hab-download-linux.tar.gz')
      expect(chef_run).not_to extract_archive_file('extract_hab')
      expect(chef_run.find_resources(:remote_file)).to be_empty
    end

    it 'installs cacerts from core and hab-sup/hab-launcher from chef, all on channel base (upgrade by default)' do
      expect(chef_run).to install_habitat_package('core/cacerts').with(channel: 'base', bldr_url: 'https://bldr.habitat.sh')
      expect(chef_run).to upgrade_habitat_package('chef/hab-sup').with(channel: 'base')
      expect(chef_run).to upgrade_habitat_package('chef/hab-launcher').with(channel: 'base')
      expect(chef_run).not_to install_habitat_package('core/hab-sup')
    end

    it 'installs the agent from chef-platform on stable and loads/starts the service' do
      expect(chef_run).to install_habitat_package('chef-platform/node-management-agent').with(channel: 'stable')
      expect(chef_run).to load_habitat_service('chef-platform/node-management-agent')
      expect(chef_run).to start_habitat_service('chef-platform/node-management-agent')
    end

    it 'writes the supervisor unit without a token and enables the service' do
      expect(chef_run).to create_template('/etc/systemd/system/hab-sup.service')
        .with(cookbook: 'chef360-node-enroll', source: 'hab-sup.service.erb', sensitive: false)
    end

    it 'enables and starts hab-sup as separate service resources, start notifying the wait' do
      expect(chef_run).to enable_service('hab-sup')
      expect(chef_run).to start_service('start_hab_sup')
      expect(chef_run.service('start_hab_sup').service_name).to eq('hab-sup')
      expect(chef_run.service('start_hab_sup')).to notify('ruby_block[wait_till_hab_sup_is_up]').to(:run).immediately
      expect(chef_run.find_resources(:service).find { |r| r.name == 'hab-sup' }.action).to eq([:enable])
      expect(chef_run.find_resource(:ruby_block, 'wait_till_hab_sup_is_up').action).to eq([:nothing])
      expect(chef_run).not_to restart_service('restart_hab_sup')
    end

    it 'registers the node through the (stubbed) platform API' do
      expect(HTTPHelper).to receive(:get_new_access_token).and_return(%w(a r))
      chef_run
    end

    it 'creates the node with accessMode agent (required by current Chef 360 releases)' do
      chef_run
      expect(HTTPHelper).to have_received(:http_request)
        .with(%r{/node/management/v1/nodes\z}, hash_including('accessMode' => 'agent'), 'post', anything, anything, anything)
    end
  end

  context 'full enrollment with hab_auth_token on Habitat 2.x' do
    let(:props) { { enroll_type: 'full', hab_auth_token: token } }

    before { stub_hab(bin: '/usr/bin/hab', major: 2) }

    it 'keeps the token off every habitat_package (no --auth on the hab command line)' do
      %w(core/cacerts chef/hab-sup chef/hab-launcher chef-platform/node-management-agent).each do |pkg|
        res = chef_run.find_resource(:habitat_package, pkg)
        expect(res).not_to be_nil, "missing #{pkg}"
        expect(res.auth_token).to be_nil
      end
    end

    it 'exposes HAB_AUTH_TOKEN in the process env only while the hab steps run, then restores it' do
      seen = []
      allow(HabHelpers).to receive(:pkg_installed?) { seen << ENV['HAB_AUTH_TOKEN'] && false }
      before_val = ENV['HAB_AUTH_TOKEN']
      chef_run
      expect(seen).not_to be_empty
      expect(seen.compact).not_to be_empty
      expect(ENV['HAB_AUTH_TOKEN']).to eq(before_val)
    end

    it 'restores HAB_AUTH_TOKEN even when a hab step raises' do
      allow(HabHelpers).to receive(:pkg_installed?).and_raise('boom')
      before_val = ENV['HAB_AUTH_TOKEN']
      expect { chef_run }.to raise_error(/boom/)
      expect(ENV['HAB_AUTH_TOKEN']).to eq(before_val)
    end

    it 'does not put the token in the supervisor unit (non-sensitive, default mode, no variable)' do
      unit = chef_run.template('/etc/systemd/system/hab-sup.service')
      expect(unit.sensitive).to be false
      expect(unit.mode).to be_nil
      expect(unit.variables).not_to have_key(:hab_auth_token)
      expect(unit.variables.to_s).not_to include(token)
    end

    it 'does not render HAB_AUTH_TOKEN in the unit template' do
      tpl = File.read(File.expand_path('../../../templates/hab-sup.service.erb', __dir__))
      expect(tpl).not_to include('HAB_AUTH_TOKEN')
    end
  end

  context 'hab_auth_token with an on-prem hab_builder_url' do
    let(:props) { { enroll_type: 'full', hab_auth_token: token, hab_builder_url: 'https://bldr.example.com' } }

    before { stub_hab(bin: '/usr/bin/hab', major: 2) }

    it 'never exports the token to hab' do
      seen = []
      allow(HabHelpers).to receive(:pkg_installed?) { seen << ENV['HAB_AUTH_TOKEN'] && false }
      stub_const('ENV', ENV.to_hash.reject { |k, _| k == 'HAB_AUTH_TOKEN' })
      chef_run
      expect(seen).not_to be_empty
      expect(seen.compact).to be_empty
    end
  end

  context 'upgrade_supervisor false' do
    let(:props) { { enroll_type: 'full', upgrade_supervisor: false } }

    before { stub_hab(bin: '/usr/bin/hab', major: 2) }

    it 'installs chef/hab-sup and chef/hab-launcher instead of upgrading' do
      expect(chef_run).to install_habitat_package('chef/hab-sup').with(channel: 'base')
      expect(chef_run).to install_habitat_package('chef/hab-launcher').with(channel: 'base')
      expect(chef_run).not_to upgrade_habitat_package('chef/hab-sup')
      expect(chef_run).not_to upgrade_habitat_package('chef/hab-launcher')
    end
  end

  context 'supervisor unit hab path' do
    before { stub_hab(bin: '/usr/local/bin/hab', major: 2) }

    it 'renders the detected hab binary into ExecStart/ExecStop' do
      allow(HabHelpers).to receive(:unit_hab_bin).and_return('/usr/local/bin/hab')
      unit = chef_run.template('/etc/systemd/system/hab-sup.service')
      expect(unit.variables[:hab_bin]).to eq('/usr/local/bin/hab')
      expect(chef_run).to render_file('/etc/systemd/system/hab-sup.service')
        .with_content(%r{^ExecStart=/usr/local/bin/hab sup run$})
        .with_content(%r{^ExecStop=/usr/local/bin/hab sup term$})
    end

    it 'renders /bin/hab when hab is at /bin/hab' do
      allow(HabHelpers).to receive(:unit_hab_bin).and_return('/bin/hab')
      expect(chef_run).to render_file('/etc/systemd/system/hab-sup.service')
        .with_content(%r{^ExecStart=/bin/hab sup run$})
        .with_content(%r{^ExecStop=/bin/hab sup term$})
    end
  end

  context 'pre-existing hab-sup unit' do
    let(:unit) { '/etc/systemd/system/hab-sup.service' }

    before do
      stub_hab(bin: '/usr/bin/hab', major: 2)
      allow(::File).to receive(:exist?).and_call_original
      allow(::File).to receive(:exist?).with(unit).and_return(true)
    end

    it 'does not restart when nothing changed' do
      expect(chef_run).not_to restart_service('restart_hab_sup')
    end

    it 'restarts and waits for the Supervisor when the unit changed' do
      allow_any_instance_of(Chef::Resource::Template).to receive(:updated_by_last_action?).and_return(true)
      expect(chef_run).to restart_service('restart_hab_sup')
      expect(chef_run.service('restart_hab_sup').service_name).to eq('hab-sup')
      expect(chef_run.service('restart_hab_sup')).to notify('ruby_block[wait_till_hab_sup_is_up]').to(:run).immediately
    end

    it 'restarts when an installed supervisor package was upgraded' do
      stub_hab(bin: '/usr/bin/hab', major: 2, pkgs_installed: true)
      allow(::File).to receive(:exist?).with(unit).and_return(true)
      allow_any_instance_of(Chef::Resource::HabitatPackage).to receive(:updated_by_last_action?).and_return(true)
      expect(chef_run).to restart_service('restart_hab_sup')
    end
  end

  context 'agent overrides' do
    let(:props) { { enroll_type: 'full', agent_origin: 'myorg', agent_channel: 'unstable' } }

    before { stub_hab(bin: '/usr/bin/hab', major: 2) }

    it 'honors agent_origin and agent_channel' do
      expect(chef_run).to install_habitat_package('myorg/node-management-agent').with(channel: 'unstable')
      expect(chef_run).to load_habitat_service('myorg/node-management-agent')
      load_res = chef_run.find_resources(:habitat_service).find { |r| r.name == 'myorg/node-management-agent' && r.action == [:load] }
      expect(load_res.channel).to eq(:unstable)
    end
  end

  context 'agent defaults come from the environment' do
    before { stub_hab(bin: '/usr/bin/hab', major: 2) }

    it 'uses AGENT_BLDR_ORIGIN / AGENT_BLDR_CHANNEL when set' do
      stub_const('ENV', ENV.to_hash.merge('AGENT_BLDR_ORIGIN' => 'envorg', 'AGENT_BLDR_CHANNEL' => 'envchan'))
      expect(chef_run).to install_habitat_package('envorg/node-management-agent').with(channel: 'envchan')
    end
  end

  context 'already enrolled (full)' do
    let(:guid) { '/hab/svc/node-management-agent/data/node_guid' }

    before do
      stub_hab(bin: '/usr/bin/hab', major: 2)
      allow(::File).to receive(:exist?).and_call_original
      allow(::File).to receive(:exist?).with(guid).and_return(true)
      allow(::File).to receive(:read).and_call_original
      allow(::File).to receive(:read).with(guid).and_return("abc\n")
    end

    it 'reuses the node id, skips the platform API and does not touch hab' do
      expect(HTTPHelper).not_to receive(:http_request)
      run = enroll_converge(props: props.merge(node_guid_file: guid))
      expect(run.node.default['enroll']['node_id']).to eq('abc')
      expect(run).not_to install_habitat_package('chef/hab-sup')
      expect(run).not_to install_habitat_package('chef-platform/node-management-agent')
    end
  end

  context ':reenroll action' do
    before { stub_hab(bin: '/usr/bin/hab', major: 2) }

    it 'runs the full enrollment' do
      run = enroll_converge(props: props, action: 'reenroll')
      expect(run).to install_habitat_package('chef-platform/node-management-agent')
    end

    it 'runs the full enrollment again even when the node is already enrolled' do
      guid = '/hab/svc/node-management-agent/data/node_guid'
      allow(::File).to receive(:exist?).and_call_original
      allow(::File).to receive(:exist?).with(guid).and_return(true)
      run = enroll_converge(props: props.merge(node_guid_file: guid), action: 'reenroll')
      expect(run).to install_habitat_package('chef-platform/node-management-agent')
      expect(run.node.default['enroll']['enrolled']).to be(false)
    end

    it 'honors enroll_type partial' do
      stub_role_link_files
      run = enroll_converge(props: { enroll_type: 'partial' }, action: 'reenroll')
      expect(run.find_resources(:habitat_package)).to be_empty
      expect(run).to enable_service('node-management-agent')
    end
  end

  context 'partial enrollment' do
    let(:props) { { enroll_type: 'partial' } }

    before do
      stub_hab(bin: '/usr/bin/hab', major: 2)
      stub_role_link_files
    end

    it 'does not use habitat resources' do
      expect(chef_run.find_resources(:habitat_package)).to be_empty
      expect(chef_run.find_resources(:habitat_service)).to be_empty
    end

    it 'downloads the agent package into the tools dir' do
      expect(chef_run).to create_remote_file(%r{/etc/chef_platform/tools/node-management-agent/chef-node-management-agent-.*linux-amd64\.tar\.gz})
    end

    it 'creates enabled+started systemd units for the agent, gohai and runner' do
      %w(node-management-agent chef-gohai courier-runner).each do |svc|
        expect(chef_run).to create_template("/etc/systemd/system/#{svc}.service")
        expect(chef_run).to enable_service(svc)
        expect(chef_run).to start_service(svc)
      end
    end

    it 'waits for the skills files with guarded ruby_blocks' do
      names = chef_run.find_resources(:ruby_block).map(&:name)
      expect(names).to include('wait_for_courier-runner-template_file', 'wait_for_default_file')
    end
  end

  context 'hab missing or too old' do
    it 'raises a clear error when hab is not installed' do
      stub_hab(bin: nil, major: nil)
      expect { chef_run }.to raise_error(/Habitat 2\.x `hab` must be installed \(it ships with Chef Infra Client 19\)/)
    end

    it 'raises when only Habitat 1.x is installed' do
      stub_hab(bin: '/usr/bin/hab', major: 1)
      expect { chef_run }.to raise_error(/Habitat 2\.x `hab` must be installed/)
    end

    it 'does not need hab for partial enrollment' do
      stub_hab(bin: nil, major: nil)
      stub_role_link_files
      expect { enroll_converge(props: { enroll_type: 'partial' }) }.not_to raise_error
    end
  end

  context 'properties replacing node[enroll] attributes' do
    before { stub_hab(bin: '/usr/bin/hab', major: 2) }

    it 'has the former attribute defaults' do
      res = chef_run.node_management_enroll('spec')
      expect(res.node_role_id).to eq('633daf9a-7aa8-4851-9b7d-88b12be9a87b')
      expect(res.tools).to eq(%w(chef-gohai courier-client inspec_interpreter node-management-agent restart-interpreter shell-interpreter chef-client-interpreter))
      expect(res.interpreters).to eq(%w(shell-interpreter inspec-interpreter restart-interpreter chef-client-interpreter))
      expect([res.nodeman_pkg, res.runner_pkg, res.gohai_pkg]).to eq(%w(node-management-agent courier-runner chef-gohai))
      expect(res.template_cookbook).to eq('chef360-node-enroll')
    end

    it 'defaults node_guid_file to the hab svc data dir' do
      run = enroll_converge(props: props.merge(node_guid_file: :default))
      expect(run.node_management_enroll('spec').node_guid_file).to eq('/hab/svc/node-management-agent/data/node_guid')
    end

    it 'honors nodeman_pkg for the agent package and the default node_guid_file' do
      run = enroll_converge(props: props.merge(nodeman_pkg: 'my-agent', node_guid_file: :default))
      expect(run).to install_habitat_package('chef-platform/my-agent')
    end

    it 'sends the node_role_id property to the platform' do
      enroll_converge(props: props.merge(node_role_id: 'role-123'))
      expect(HTTPHelper).to have_received(:http_request)
        .with(%r{/role\z}, hash_including('roleId' => 'role-123'), 'post', anything, anything, anything)
    end

    it 'renders templates from template_cookbook' do
      run = enroll_converge(props: props.merge(template_cookbook: 'other'))
      expect(run.template('/etc/systemd/system/hab-sup.service').cookbook).to eq('other')
    end
  end

  context 'unsupported enroll_type' do
    let(:props) { { enroll_type: 'bogus' } }

    before { stub_hab(bin: '/usr/bin/hab', major: 2) }

    it 'raises (property validation)' do
      expect { chef_run }.to raise_error(Chef::Exceptions::ValidationFailed, /enroll_type/)
    end
  end

  # Partial enrollment decision matrix: enrolled? x upgrade_skills.
  context 'partial enrollment matrix (enrolled? x upgrade_skills)' do
    let(:tools_dir) { Dir.mktmpdir('tools') }
    let(:guid) { "#{tools_dir}/node-management-agent/data/node_guid" }
    let(:enrolled) { false }
    let(:upgrade) { false }
    let(:tool_dirs) { %w(chef-gohai courier-runner inspec-interpreter node-management-agent restart-interpreter shell-interpreter chef-client-interpreter) }
    let(:props) { { enroll_type: 'partial', chef_tools_dir_path: tools_dir, upgrade_skills: upgrade } }

    before do
      stub_hab(bin: '/usr/bin/hab', major: 2)
      stub_role_link_files
      if enrolled
        tool_dirs.each do |t|
          FileUtils.mkdir_p("#{tools_dir}/#{t}")
          FileUtils.touch("#{tools_dir}/#{t}/#{t}")
          File.write("#{tools_dir}/#{t}/current_version", "v1.2.3\n")
        end
        FileUtils.mkdir_p(File.dirname(guid))
        File.write(guid, "abc\n")
      end
    end

    after { FileUtils.rm_rf(tools_dir) }

    context 'not enrolled, upgrade_skills false' do
      it 'performs the normal partial enrollment' do
        expect(chef_run).to create_remote_file(/node-management-agent.*\.tar\.gz/)
        expect(chef_run).to create_template('/etc/systemd/system/node-management-agent.service')
      end
    end

    context 'not enrolled, upgrade_skills true (new node)' do
      let(:upgrade) { true }

      it 'performs the normal partial enrollment' do
        expect(chef_run).to create_remote_file(/node-management-agent.*\.tar\.gz/)
        expect(chef_run).to create_template('/etc/systemd/system/node-management-agent.service')
        expect(chef_run).to create_template('/etc/systemd/system/courier-runner.service')
      end
    end

    context 'enrolled, upgrade_skills false' do
      let(:enrolled) { true }

      it 'does nothing and does not contact the server' do
        expect(HTTPHelper).not_to receive(:get_text)
        expect(chef_run.find_resources(:remote_file)).to be_empty
        expect(chef_run.find_resources(:template)).to be_empty
        expect(chef_run.find_resources(:file)).to be_empty
      end
    end

    context 'enrolled, upgrade_skills true' do
      let(:enrolled) { true }
      let(:upgrade) { true }

      it 'checks versions and downloads nothing when everything is current (idempotent)' do
        expect(HTTPHelper).to receive(:get_text).at_least(:once).and_return("v1.2.3\n")
        expect(chef_run.find_resources(:remote_file)).to be_empty
        expect(chef_run.find_resources(:file).map(&:name).grep(/current_version|latest/)).to be_empty
      end

      it 'downloads and records the version when a newer one is available' do
        allow(HTTPHelper).to receive(:get_text).and_return("v1.3.0\n")
        expect(chef_run).to create_remote_file(%r{node-management-agent/chef-node-management-agent-v1\.3\.0-})
        expect(chef_run).to create_file("#{tools_dir}/node-management-agent/current_version").with(content: 'v1.3.0')
      end
    end
  end
end
