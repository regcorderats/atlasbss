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

const function find_option(predicate: (text: string) -> boolean): TextButton?
	for _, child in Options:GetChildren() do
		if child:IsA("TextButton") and child.Visible and predicate(child.Text) then
			return child
		end
	end
	return nil
end

const function pick_option(is_rbc: boolean): TextButton?
	if is_rbc then
		-- Matches both "Start Round N of Robo Bear's Challenge." and
		-- "Spend 1 Robo Pass to start Robo Bear's Challenge." even when
		-- Beesmas inserts "Give Present to Robo Bear." at Option1.
		const start_btn = find_option(function(text)
			return string.find(text, "Start Round", 1, true) ~= nil
				or string.find(text, "start Robo Bear", 1, true) ~= nil
		end)
		if start_btn then
			return start_btn
		end
	end

	const cancel_btn = find_option(function(text)
		return string.find(text, "Cancel", 1, true) ~= nil
	end)
	if cancel_btn then
		return cancel_btn
	end

	const fallback = find_option(function(text)
		return string.find(text, "Present", 1, true) == nil and string.find(text, "rules", 1, true) == nil
	end)
	return fallback or Options.Option1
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

	while Dialog.Visible and RunService.Heartbeat:Wait() do
		if Context.Cancelled then
			return false
		end

		const text = Dialog.TextBox.Text
		const options_visible = Options.Visible

		if text ~= last_text or options_visible ~= last_options then
			last_text = text
			last_options = options_visible
			last_change = os.clock()
		elseif os.clock() - last_change >= DIALOG_STALL_TIMEOUT then
			const console = assert(State.Console)
			console.Warn("NPC dialog stalled")
			return false
		end

		if options_visible then
			if os.clock() - last_option_click >= 0.25 then
				const option = pick_option(is_rbc)
				if option then
					last_option_click = os.clock()
					fire_button(option)
				end
			end
		else
			fire_button(Dialog.ButtonOverlay)
		end
	end

	if is_rbc then
		State.TalkingToRoboBear = nil
	end

	return true
end

return {
	Gui = Dialog,
	Run = DoDialog,
}
