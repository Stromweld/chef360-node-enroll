# frozen_string_literal: true

# Chef 19's `use` cannot resolve a `use` issued from inside another partial (it looks for
# lib/chef/_partial/_x.rb and raises ENOENT). Only the resource files may call `use`.
describe 'resources/_partial partials' do
  root = File.expand_path('../../../resources', __dir__)

  Dir.glob(File.join(root, '_partial', '*.rb')).sort.each do |partial|
    it "#{File.basename(partial)} does not call `use`" do
      offenders = File.readlines(partial).grep(/^\s*use\s+['"]/)
      expect(offenders).to be_empty
    end
  end

  Dir.glob(File.join(root, 'node_management_enroll*.rb')).sort.each do |res|
    it "#{File.basename(res)} only uses partials that exist" do
      File.readlines(res).grep(%r{^use\s+['"]_partial/(\w+)['"]}) { Regexp.last_match(1) }.each do |name|
        expect(File).to exist(File.join(root, '_partial', "#{name}.rb"))
      end
    end
  end
end

describe 'resources/ layout' do
  root = File.expand_path('../../../resources', __dir__)

  it 'has a single node_management_enroll resource file' do
    expect(Dir.glob(File.join(root, 'node_management_enroll*.rb')).map { |f| File.basename(f) }).to eq(['node_management_enroll.rb'])
  end

  it 'uses every partial and keeps each one under 250 lines' do
    used = File.read(File.join(root, 'node_management_enroll.rb')).scan(%r{^use\s+'_partial/(\w+)'}).flatten
    files = Dir.glob(File.join(root, '_partial', '*.rb')).sort
    expect(files.map { |f| File.basename(f, '.rb') }).to match_array(used)
    files.each { |f| expect(File.readlines(f).size).to be < 250 }
  end
end
