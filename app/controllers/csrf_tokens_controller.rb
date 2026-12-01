# The session's current CSRF token, for a page opened before it was renewed (a sign-in in another tab): its JSON saves,
# refused with X-CSRF-Expired, fetch this one and are sent again (lib/csrf_fetch.js). Signed-in users only, never cached.
class CsrfTokensController < ApplicationController
  def show
    response.set_header("Cache-Control", "no-store")
    render json: { token: form_authenticity_token }
  end
end
