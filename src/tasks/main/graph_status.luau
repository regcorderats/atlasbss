const Manager = require("@s/core/manager")
const StateConfig = require("@s/core/config").State
const Webhook = require("@s/features/webhook")

Manager.Add("graph_status", function()
	Webhook.MarkMain()
	return true
end)

const enabled = StateConfig.webhook_graph or StateConfig.dashboard or nil
Manager.EnabledTasks.graph_status = enabled
Webhook.Refresh()

return nil
