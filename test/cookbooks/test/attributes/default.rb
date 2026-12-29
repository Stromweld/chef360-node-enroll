# frozen_string_literal: true

# Kitchen-only inputs, fed to the node_management_enroll properties by the test recipes.
# chef_platform_url / access_key / secret_key / cohort_id come from kitchen attributes
# (placeholders unless CHEF360_* is set on the host); nothing secret is stored here.
default['enroll']['api_port'] = '31000'
default['enroll']['working_dir_path'] = '/tmp'
