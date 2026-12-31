const Config = require("@s/core/config")
const StateConfig = Config.State
const OnChange = Config.OnChange

const Manager = require("@s/core/manager")
const State = require("@s/state")
const Integrations = require("@s/integrations")
const Webhook = require("@s/features/webhook")

const function refresh_webhook()
	Webhook.Refresh()
end

const function refresh_graph()
	const enabled = StateConfig.webhook_graph or StateConfig.dashboard or nil
	Manager.EnabledTasks.graph_status = enabled
	Manager.EnabledTasks.farm_graph_status = enabled
	Webhook.Refresh()
end

OnChange("webhook", refresh_webhook)
OnChange("webhook_url", refresh_webhook)
OnChange("webhook_interval", refresh_webhook)
OnChange("webhook_test", function()
	Webhook.SendTest()
end)

OnChange("webhook_graph", refresh_graph)
OnChange("webhook_graph_url", refresh_graph)
OnChange("webhook_graph_test", function()
	Webhook.SendGraphTest()
end)

OnChange("dashboard", refresh_graph)
OnChange("dashboard_copy", function()
	const notify = assert(State.Notify)
	const link = Integrations.GetUrl("", "dashboard")
	const ok, err = pcall(setclipboard, link)

	if ok then
		notify("Dashboard", `Copied dashboard link: {link}`, { Type = "success" })
	else
		notify("Dashboard", `Copy failed: {err}`, { Type = "error" })
	end
end)

return nil
