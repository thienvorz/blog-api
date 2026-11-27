require "test_helper"

# Settings the production deployment (Render + Neon) depends on.
class DeploymentTest < ActionDispatch::IntegrationTest
  test "GET /up is the health check" do
    get "/up"

    assert_response :ok
  end

  test "production never runs the seeds from db:prepare" do
    # bin/docker-entrypoint runs db:prepare on every boot. On an empty database
    # it would load the schema and then run db/seeds.rb, which aborts in
    # production and would crash the first deploy.
    production = ActiveRecord::Base.configurations.configs_for(env_name: "production", name: "primary")

    assert_not production.seeds?
  end
end
