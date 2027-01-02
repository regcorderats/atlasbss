const Listeners = require("@s/core/listeners")
const Remotes = require("@s/remotes")

local server_time_offset = 0
local calibrated = false

const function Calibrate(sample: number)
	if math.abs(sample) > 90 then
		return
	end

	if not calibrated or math.abs(sample - server_time_offset) > 5 then
		server_time_offset = sample
		calibrated = true
	elseif sample < server_time_offset then
		server_time_offset = server_time_offset * 0.5 + sample * 0.5
	else
		server_time_offset = server_time_offset * 0.9 + sample * 0.1
	end
end

const function Now(): number
	return workspace:GetServerTimeNow() - server_time_offset
end

const function Offset(): number
	return server_time_offset
end

const buff_event = Remotes.Events:FindFirstChild("ServerBuffEvent")
if buff_event and buff_event:IsA("RemoteEvent") then
	Listeners.Add(
		"server_time_sync",
		buff_event.OnClientEvent:Connect(
			function(action: unknown, buff_name: unknown, start_ts: unknown, dur_arg: unknown)
				-- Calibrate client-vs-server GetServerTimeNow() offset on fresh short non-FillDur buffs
				-- (excludes long saved buffs sent on rejoin/load that could have an old Start timestamp)
				if
					action ~= "Apply"
					or type(buff_name) ~= "string"
					or type(start_ts) ~= "number"
					or start_ts <= 1000000000
					or type(dur_arg) ~= "number"
					or dur_arg <= 0
					or dur_arg > 60
				then
					return
				end

				const ok_def, buff_def = pcall(Remotes.BuffsModule.Get, buff_name)
				if
					ok_def
					and type(buff_def) == "table"
					and not buff_def.FillDur
					and not buff_def.FixedDur
					and not buff_def.VariableDur
				then
					Calibrate(workspace:GetServerTimeNow() - start_ts)
				end
			end
		)
	)
end

return {
	Now = Now,
	Offset = Offset,
	Calibrate = Calibrate,
}
