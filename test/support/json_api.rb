# frozen_string_literal: true

# One JSON request of a Rack::Test case: the parsed answer, which must be JSON. api sends the case's @csrf; a case whose
# calls choose the token (nil = none) defines its own over json_request.
module JsonApi
  def api(verb, path, body = nil) = json_request(verb, path, body, @csrf)

  def json_request(verb, path, body, csrf)
    headers = { "CONTENT_TYPE" => "application/json", "HTTP_ACCEPT" => "application/json" }
    headers["HTTP_X_CSRF_TOKEN"] = csrf if csrf
    public_send(verb, path, body && JSON.generate(body), headers)
    assert_equal "application/json", last_response.content_type.split(";").first,
                 "#{verb} #{path}: #{last_response.body[0, 200]}"
    JSON.parse(last_response.body)
  end
end
