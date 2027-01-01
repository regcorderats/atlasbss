const State = require("@s/state")
const Context = State.Context

const Services = require("@s/services")
const RunService = Services.RunService
const Player = Services.LocalPlayer

const Dialog = Player.PlayerGui.ScreenGui.NPC
const Options = Dialog.OptionFrame

const SecureCall = require("@s/remotes/secure_call")
const Mask = Player.PlayerGui.Camera.Controllers.NPC

const DIALOG_STALL_TIMEOUT = 10
const RBC_DIALOG_WINDOW = 15
const RBC_PENDING_WINDOW = 5
const STUCK_OPTION_CLICKS = 4

const function is_option_enabled(button: TextButton): boolean
	-- BSS's NPC controller dims disabled options (TextTransparency = 0.65, AutoButtonColor = false)
	-- and ignores clicks on them when StatReqs.Check fails.
	return button.Visible and button.AutoButtonColor and button.TextTransparency < 0.25
end

const function find_option(predicate: (text: string) -> boolean, require_enabled: boolean?): TextButton?
	for _, child in Options:GetChildren() do
		if
			child:IsA("TextButton")
			and child.Visible
			and (not require_enabled or is_option_enabled(child))
			and predicate(child.Text)
		then
			return child
		end
	end
	return nil
end

const function pick_option(is_rbc: boolean, force_cancel: boolean): (TextButton?, boolean)
	if is_rbc and not force_cancel then
		-- Matches both "Start Round N of Robo Bear's Challenge." and
		-- "Spend 1 Robo Pass to start Robo Bear's Challenge." even when
		-- Beesmas inserts "Give Present to Robo Bear." at Option1.
		-- Only pick it when enabled; if a round is already running or passes are 0,
		-- BSS disables the button and we fall through to Cancel immediately.
		const start_btn = find_option(function(text)
			return string.find(text, "Start Round", 1, true) ~= nil
				or string.find(text, "start Robo Bear", 1, true) ~= nil
		end, true)
		if start_btn then
			return start_btn, true
		end
	end

	const cancel_btn = find_option(function(text)
		return string.find(text, "Cancel", 1, true) ~= nil
	end, true)
	if cancel_btn then
		return cancel_btn, false
	end

	const fallback = find_option(function(text)
		return string.find(text, "Present", 1, true) == nil and string.find(text, "rules", 1, true) == nil
	end, true)
	if fallback then
		return fallback, false
	end

	const any_enabled = find_option(function()
		return true
	end, true)
	return any_enabled, false
end

const function fire_button(button: GuiButton)
	const conns = getconnections(button.MouseButton1Click)
	for _, conn in conns do
		const fn = conn.Function
		if fn then
			SecureCall(fn, Mask)
		end
	end
end

const function DoDialog(): boolean
	const talked_at = State.TalkingToRoboBear
	const is_rbc = talked_at ~= nil and os.clock() - talked_at < RBC_DIALOG_WINDOW

	local last_text = Dialog.TextBox.Text
	local last_options = Options.Visible
	local last_change = os.clock()
	local last_option_click = 0
	local option_clicks = 0
	local force_cancel = false
	local last_clicked_rbc_start = false
	local accepted_rbc_start = false

	while Dialog.Visible and RunService.Heartbeat:Wait() do
		if Context.Cancelled then
			return false
		end

		const text = Dialog.TextBox.Text
		const options_visible = Options.Visible

		if text ~= last_text or options_visible ~= last_options then
			if last_options and not options_visible and last_clicked_rbc_start then
				accepted_rbc_start = true
			end
			last_text = text
			last_options = options_visible
			last_change = os.clock()
			option_clicks = 0
			force_cancel = false
		elseif os.clock() - last_change >= DIALOG_STALL_TIMEOUT then
			const console = assert(State.Console)
			console.Warn("NPC dialog stalled")
			return false
		end

		if options_visible then
			if os.clock() - last_option_click >= 0.25 then
				const option, is_rbc_start = pick_option(is_rbc, force_cancel)
				if option then
					last_option_click = os.clock()
					last_clicked_rbc_start = is_rbc_start
					option_clicks += 1
					if not force_cancel and option_clicks >= STUCK_OPTION_CLICKS then
						force_cancel = true
					end
					fire_button(option)
					if is_rbc_start and not Options.Visible then
						accepted_rbc_start = true
					end
				end
			end
		else
			fire_button(Dialog.ButtonOverlay)
		end
	end

	if is_rbc then
		State.TalkingToRoboBear = nil
		if accepted_rbc_start then
			-- Hold off re-interacting with Robo Bear while the server opens RoboBearPrompt
			-- (or starts the challenge) after SelectNPCOption finishes.
			State.RoboBearPendingUntil = os.clock() + RBC_PENDING_WINDOW
		end
	end

	return true
end

return {
	Gui = Dialog,
	Run = DoDialog,
}
