# frozen_string_literal: true

require 'spec_helper'

describe 'node_management_enroll (macOS)' do
  before do
    stub_platform_api
    stub_hab(bin: nil, major: nil)
    stub_role_link_files
  end

  let(:props) { { enroll_type: 'partial' } }
  let(:chef_run) { enroll_converge(platform: 'mac_os_x', version: '12', props: props) }

  context 'full enrollment' do
    let(:props) { { enroll_type: 'full' } }

    it 'raises because it is not supported' do
      expect { chef_run }.to raise_error(/Full enrollment on MacOS is not supported/)
    end

    it 'does not contact the platform' do
      expect(HTTPHelper).not_to receive(:http_request)
      expect { chef_run }.to raise_error(/not supported/)
    end
  end

  context 'partial enrollment' do
    it 'does not use habitat resources' do
      expect(chef_run.find_resources(:habitat_package)).to be_empty
      expect(chef_run.find_resources(:habitat_service)).to be_empty
    end

    it 'creates launchd plists for the agent, gohai and runner owned by root:wheel' do
      %w(node-management-agent chef-gohai courier-runner).each do |svc|
        expect(chef_run).to create_template("/var/root/Library/LaunchAgent/#{svc}.plist")
          .with(owner: 'root', group: 'wheel', mode: '0644', source: 'tool.plist.erb')
      end
    end

    it 'bootstraps each launchd job unless it is already listed' do
      %w(node-management-agent chef-gohai courier-runner).each do |svc|
        expect(chef_run).to run_execute("load_#{svc}").with(command: "launchctl bootstrap system /var/root/Library/LaunchAgent/#{svc}.plist")
      end
    end

    it 'skips the launchctl bootstrap when the job is already loaded' do
      allow_any_instance_of(Chef::Mixin::ShellOut).to receive(:shell_out)
        .and_return(double('shellout', stdout: "123 0 node-management-agent\n", exitstatus: 0))
      expect(chef_run).not_to run_execute('load_node-management-agent')
      expect(chef_run).to run_execute('load_chef-gohai')
    end
  end

  context ':reenroll action' do
    it 'runs the partial enrollment again even when already enrolled' do
      guid = '/etc/chef_platform/tools/node-management-agent/data/node_guid'
      allow(::File).to receive(:exist?).and_call_original
      allow(::File).to receive(:exist?).with(guid).and_return(true)
      run = enroll_converge(platform: 'mac_os_x', version: '12', props: props, action: 'reenroll')
      expect(run).to create_template('/var/root/Library/LaunchAgent/node-management-agent.plist')
      expect(run.node.default['enroll']['enrolled']).to be(false)
    end

    it 'raises for full enrollment, without contacting the platform' do
      expect(HTTPHelper).not_to receive(:http_request)
      expect { enroll_converge(platform: 'mac_os_x', version: '12', props: { enroll_type: 'full' }, action: 'reenroll') }
        .to raise_error(/Full enrollment on MacOS is not supported/)
    end
  end

  context 'already enrolled, upgrade_skills false' do
    let(:guid) { '/etc/chef_platform/tools/node-management-agent/data/node_guid' }

    before do
      allow(::File).to receive(:exist?).and_call_original
      allow(::File).to receive(:exist?).with(guid).and_return(true)
      allow(::File).to receive(:read).and_call_original
      allow(::File).to receive(:read).with(guid).and_return("abc\n")
    end

    it 'does nothing' do
      expect(chef_run.find_resources(:template)).to be_empty
      expect(chef_run.node.default['enroll']['node_id']).to eq('abc')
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
        expect(chef_run).to create_template('/var/root/Library/LaunchAgent/node-management-agent.plist')
      end
    end

    context 'not enrolled, upgrade_skills true (new node)' do
      let(:upgrade) { true }

      it 'performs the normal partial enrollment' do
        expect(chef_run).to create_remote_file(/node-management-agent.*\.tar\.gz/)
        expect(chef_run).to create_template('/var/root/Library/LaunchAgent/node-management-agent.plist')
        expect(chef_run).to create_template('/var/root/Library/LaunchAgent/courier-runner.plist')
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
