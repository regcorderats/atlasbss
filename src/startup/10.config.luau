const State = require("@s/state")
const Config = require("@s/core/config")
const UpdateConfigLabels = require("@s/ui_config_actions/10.config")

UpdateConfigLabels()

const console = State.Console
if console then
	console.Log(`Loaded config "{State.ActiveConfig}" ({Config.CountCustom()} saved settings)`)
end

return nil
