# frozen_string_literal: true

require 'spec_helper'

describe 'node_management_enroll (windows)' do
  before do
    stub_platform_api
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('ProgramData').and_return('C:/ProgramData')
    allow(ENV).to receive(:[]).with('SystemDrive').and_return('C:')
  end

  let(:token) { EnrollSpecHelpers::TOKEN_VALUE }
  let(:props) { { enroll_type: 'full', working_dir_path: 'C:/Windows/Temp' } }
  let(:chef_run) { enroll_converge(platform: 'windows', version: '2022', props: props) }

  context 'partial enrollment' do
    let(:props) { { enroll_type: 'partial' } }

    before { stub_hab(bin: nil, major: nil) }

    it 'raises because it is not supported' do
      expect { chef_run }.to raise_error(/Partial enrollment on Windows is not yet supported/)
    end

    it 'raises for :reenroll too, without contacting the platform' do
      expect(HTTPHelper).not_to receive(:http_request)
      expect { enroll_converge(platform: 'windows', version: '2022', props: props, action: 'reenroll') }
        .to raise_error(/Partial enrollment on Windows is not yet supported/)
    end
  end

  context 'full enrollment on Chef 19 (hab 2.x preinstalled)' do
    before { stub_hab(bin: 'C:/hab/bin/hab.exe', major: 2) }

    it 'does not download or bootstrap hab (it ships with Chef Infra Client 19)' do
      expect(chef_run.find_resources(:remote_file)).to be_empty
      expect(chef_run.resource_collection.all_resources.select { |r| r.declared_type == :archive_file }).to be_empty
      expect(chef_run).not_to add_windows_path('C:/ProgramData/Habitat')
    end

    it 'installs windows-service, hab-sup and hab-launcher from the chef origin on base' do
      expect(chef_run).to install_habitat_package('chef/windows-service').with(channel: 'base')
      expect(chef_run).to upgrade_habitat_package('chef/hab-sup').with(channel: 'base')
      expect(chef_run).to upgrade_habitat_package('chef/hab-launcher').with(channel: 'base')
      expect(chef_run).not_to install_habitat_package('core/windows-service')
    end

    it 'starts the Habitat Windows service and waits for the Supervisor' do
      expect(chef_run).to start_windows_service('Habitat')
      expect(chef_run.find_resources(:ruby_block).map(&:name)).to include('wait_till_hab_sup_is_up')
    end

    it 'installs the agent from chef-platform/stable' do
      expect(chef_run).to install_habitat_package('chef-platform/node-management-agent').with(channel: 'stable')
      expect(chef_run).to load_habitat_service('chef-platform/node-management-agent')
    end

    it 'does not set a token when none is given' do
      expect(chef_run.find_resources(:env)).to be_empty
      expect(chef_run.find_resource(:ruby_block, 'set_hab_service_auth_token')).to be_nil
    end
  end

  context ':reenroll action (full)' do
    before { stub_hab(bin: 'C:/hab/bin/hab.exe', major: 2) }

    it 'runs the full enrollment even when the node is already enrolled' do
      guid = 'c:\\hab\\svc\\node-management-agent\\data\\node_guid'
      allow(::File).to receive(:exist?).and_call_original
      allow(::File).to receive(:exist?).with(guid).and_return(true)
      run = enroll_converge(platform: 'windows', version: '2022', props: props, action: 'reenroll')
      expect(run).to install_habitat_package('chef-platform/node-management-agent')
      expect(run).to start_windows_service('Habitat')
      expect(run.node.default['enroll']['enrolled']).to be(false)
    end
  end

  context 'full enrollment with hab_auth_token, Habitat 2.x' do
    let(:props) { { enroll_type: 'full', working_dir_path: 'C:/Windows/Temp', hab_auth_token: token } }

    before { stub_hab(bin: 'C:/hab/bin/hab.exe', major: 2) }

    it 'does not write the token to HabService.dll.config or any env resource' do
      expect(chef_run.find_resources(:env)).to be_empty
      expect(chef_run.find_resources(:windows_env)).to be_empty
      expect(chef_run.find_resource(:ruby_block, 'set_hab_service_auth_token')).to be_nil
    end

    it 'keeps the token off every habitat_package command line' do
      %w(chef/windows-service chef/hab-sup chef/hab-launcher chef-platform/node-management-agent).each do |pkg|
        expect(chef_run.find_resource(:habitat_package, pkg).auth_token).to be_nil
      end
    end

    it 'restores HAB_AUTH_TOKEN in the process env after the hab steps' do
      before_val = ENV['HAB_AUTH_TOKEN']
      chef_run
      expect(ENV['HAB_AUTH_TOKEN']).to eq(before_val)
    end
  end

  context 'hab missing or too old' do
    it 'raises a clear error when hab is not installed' do
      stub_hab(bin: nil, major: nil)
      expect { chef_run }.to raise_error(/Habitat 2\.x `hab` must be installed \(it ships with Chef Infra Client 19\)/)
    end

    it 'raises when only Habitat 1.x is installed' do
      stub_hab(bin: 'C:/ProgramData/Habitat/hab.exe', major: 1)
      expect { chef_run }.to raise_error(/Habitat 2\.x `hab` must be installed/)
    end
  end

  context 'properties replacing node[enroll] attributes' do
    before { stub_hab(bin: 'C:/hab/bin/hab.exe', major: 2) }

    it 'defaults node_guid_file to the Windows hab svc data dir' do
      run = enroll_converge(platform: 'windows', version: '2022', props: props.merge(node_guid_file: :default))
      expect(run.node_management_enroll('spec').node_guid_file).to eq('c:\\hab\\svc\\node-management-agent\\data\\node_guid')
    end
  end

  context 'Habitat 2.x with upgrade_supervisor false' do
    let(:props) { { enroll_type: 'full', working_dir_path: 'C:/Windows/Temp', upgrade_supervisor: false } }

    before { stub_hab(bin: 'C:/hab/bin/hab.exe', major: 2) }

    it 'installs rather than upgrades the supervisor' do
      expect(chef_run).to install_habitat_package('chef/hab-sup')
      expect(chef_run).not_to upgrade_habitat_package('chef/hab-sup')
    end
  end
end
