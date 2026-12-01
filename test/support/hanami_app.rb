# frozen_string_literal: true

# The app under test for Rack::Test, and its database connection.
module HanamiApp
  def app = Hanami.app
end

module HanamiDb
  def db = Hanami.app["db.gateway"].connection
end
