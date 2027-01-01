# frozen_string_literal: true

# Chef 360 root CA for the Habitat tooling (full enrollment). Only for https platform URLs.
action_class do
  private

  def create_hab_cert
    return unless new_resource.chef_platform_url.start_with?('https')

    windows = platform?('windows')
    ssl_dir = windows ? 'C:\\hab\\cache\\ssl' : '/hab/cache/ssl'

    directory ssl_dir do
      recursive true
    end

    file "#{ssl_dir}#{windows ? '\\' : '/'}root_ca.pem" do
      content new_resource.root_ca
      action :create
    end
  end
end
