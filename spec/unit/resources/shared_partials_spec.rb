# frozen_string_literal: true

# Chef 19's `use` cannot resolve a `use` issued from inside another partial (it looks for
# lib/chef/shared/_x.rb and raises ENOENT). Only the resource files may call `use`.
describe 'resources/shared partials' do
  root = File.expand_path('../../../resources', __dir__)

  Dir.glob(File.join(root, 'shared', '*.rb')).sort.each do |partial|
    it "#{File.basename(partial)} does not call `use`" do
      offenders = File.readlines(partial).grep(/^\s*use\s+['"]/)
      expect(offenders).to be_empty
    end
  end

  Dir.glob(File.join(root, 'node_management_enroll_*.rb')).sort.each do |res|
    it "#{File.basename(res)} only uses partials that exist" do
      File.readlines(res).grep(%r{^use\s+['"]shared/(\w+)['"]}) { Regexp.last_match(1) }.each do |name|
        expect(File).to exist(File.join(root, 'shared', "#{name}.rb"))
      end
    end
  end
end
