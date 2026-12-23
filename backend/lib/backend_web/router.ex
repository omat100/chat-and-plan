defmodule BackendWeb.Router do
  use BackendWeb, :router

  pipeline :api do
    plug(:accepts, ["json"])
  end

  scope "/api", BackendWeb do
    pipe_through(:api)

    get("/hello", HelloController, :index)
    post("/auth/register", AuthController, :register)
    post("/auth/login", AuthController, :login)
    get("/auth/me", AuthController, :me)

    post("/chat/:convo_id/add", ChatController, :add_member)
    post("/chat/create", ChatController, :create_chat)
    get("/chat/:convo_id", ChatController, :chat_getter)
    post("/chat/:convo_id", ChatController, :message_sender)

    # all ui helpers
    get("/chat/search/:username", ChatController, :search_user)
    get("/chat/:convo_id/members", ChatController, :get_members)
    get("/chat/:convo_id/search/:text", ChatController, :search_by_text)
    get("/chat/all", ChatController, :get_chats)
  end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:backend, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through([:fetch_session, :protect_from_forgery])

      live_dashboard("/dashboard", metrics: BackendWeb.Telemetry)
      forward("/mailbox", Plug.Swoosh.MailboxPreview)
    end
  end
end
