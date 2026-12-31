const Manager = require("@s/core/manager")
const StateConfig = require("@s/core/config").State
const Webhook = require("@s/features/webhook")

Manager.Add("farm_graph_status", function()
	Webhook.MarkFarming()
	return true
end)

Manager.EnabledTasks.farm_graph_status = StateConfig.webhook_graph or StateConfig.dashboard or nil
return nil
