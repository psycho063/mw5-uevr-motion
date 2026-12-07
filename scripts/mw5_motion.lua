-- MW5 Motion settings panel. Copy this file to the "scripts" folder of the UEVR
-- profile. The panel appears in the UEVR menu under LuaLoader > MW5 Motion.
-- The plugin checks every value, applies it and saves it to mw5_motion.cfg.
local protocol = 1
local command_event = "mw5.motion.command.v1"
local snapshot_event = "mw5.motion.snapshot.v1"

local status = nil
local frame, last_snapshot, last_drawn, last_telemetry = 0, 0, -1000, -1000
local request = 0
local error_text = nil
-- One set of these for the general settings and one for the current chassis.
-- draft: the values that the panel shows. held: sliders that are being dragged.
-- ready: changes that wait to be sent. sent: the request that carried a change,
-- so that an older answer from the plugin cannot undo it on screen.
local function new_store() return {draft = {}, held = {}, ready = {}, sent = {}} end
local general, chassis = new_store(), new_store()

local function send(action, values)
    request = request + 1
    local lines = {tostring(protocol), tostring(request), action}
    if values then
        for key, value in pairs(values) do
            local text = type(value) == "boolean" and (value and "true" or "false") or tostring(value)
            lines[#lines + 1] = key .. "=" .. text
        end
    end
    uevr.api:dispatch_custom_event(command_event, table.concat(lines, "\n"))
    return request
end

local function flush(store, action)
    if not status or not next(store.ready) then return end
    local id = send(action, store.ready)
    for key, _ in pairs(store.ready) do store.sent[key] = id end
    store.ready = {}
end

local function accept(store, values, answered)
    for key, value in pairs(values) do
        local waiting = store.sent[key]
        if waiting and answered >= waiting then store.sent[key], waiting = nil, nil end
        if not waiting and not store.held[key] and store.ready[key] == nil then store.draft[key] = value end
    end
end

uevr.sdk.callbacks.on_lua_event(function(event, text)
    if event ~= snapshot_event then return end
    local ok, value = pcall(json.load_string, text)
    if not ok or type(value) ~= "table" or value.protocol ~= protocol or type(value.settings) ~= "table" then
        error_text = "The panel script and the plugin are different versions. Install matching files."
        return
    end
    local answered = value.request or 0
    if status and status.chassis ~= value.chassis then chassis = new_store() end
    status = value
    last_snapshot = frame
    error_text = value.error ~= "" and value.error or nil
    accept(general, value.settings, answered)
    local own = value.chassis_settings or {}
    accept(chassis, own, answered)
    for key, _ in pairs(chassis.draft) do
        if own[key] == nil and not chassis.held[key] and chassis.ready[key] == nil and not chassis.sent[key] then
            chassis.draft[key] = nil
        end
    end
end)

uevr.sdk.callbacks.on_frame(function()
    frame = frame + 1
    if status and frame - last_snapshot > 900 then status = nil end
    flush(general, "set")
    flush(chassis, "set_chassis")
    local open = frame - last_drawn < 30
    -- The telemetry page asks for fresh values several times a second.
    local watching = frame - last_telemetry < 30
    if (not status and frame % 120 == 1) or (open and frame % 90 == 0) or (watching and frame % 8 == 0) then send("get") end
end)

local function text(s) imgui.text(tostring(s)) end
local function heading(label)
    imgui.spacing()
    imgui.text_colored(label, 0xFF8FC9EC)
end

local function slider(store, label, key, format)
    local meta = status.keys[key]
    if not meta then return end
    local current = store.draft[key]
    if type(current) ~= "number" then current = meta.def end
    local changed, value = imgui.slider_float(label, current, meta.min, meta.max, format or "%.2f")
    -- A slider sends its value when it is released, not while it is dragged.
    local active = imgui.is_item_active()
    if changed then
        store.draft[key], store.held[key] = value, true
    end
    if store.held[key] and not active then
        store.ready[key], store.held[key] = store.draft[key], nil
    end
end

local function check(label, key)
    if not status.keys[key] then return end
    local changed, value = imgui.checkbox(label, general.draft[key] == true)
    if changed then general.draft[key], general.ready[key] = value, value end
end

local function defaults(id, keys)
    if imgui.button("Reset this group to defaults##" .. id) then
        for _, key in ipairs(keys) do
            local meta = status.keys[key]
            if meta then general.draft[key], general.ready[key], general.held[key] = meta.def, meta.def, nil end
        end
    end
end

local function bounce()
    slider(general, "Comfort level (G)", "HeaveComfortG")
    text("Higher: running bounces harder. Lower: running is softer.")
    slider(general, "Heave gain", "HeaveGain")
    text("Higher: all up and down motion is stronger. Lower: weaker.")
    slider(general, "Heave limit (G)", "HeaveLimitG")
    text("Higher: jumps and landings hit harder. Lower: softer.")
    check("Safety net for mechs without bounce data", "HeaveSafetyNet")
    defaults("bounce", {"HeaveComfortG", "HeaveGain", "HeaveLimitG", "HeaveSafetyNet"})
    heading("Softer bounce at a fast pace")
    text("Fast steps rattle. This scales the running bounce down as the steps get faster.")
    text("A mech takes about 1 step a second at a slow walk and 2 at a full run.")
    check("Soften the bounce as the steps get faster", "HeaveCadenceEnable")
    slider(general, "Starts at (steps per second)", "HeaveCadenceStart")
    text("Higher: only faster mechs are softened. Lower: slower mechs are softened too.")
    slider(general, "Complete at (steps per second)", "HeaveCadenceFull")
    text("Higher: the reduction comes in more gradually. Lower: it is reached sooner.")
    slider(general, "Share of the bounce left at a full run", "HeaveCadenceMin")
    text("Higher: more bounce at top speed. Lower: less. 1 leaves the bounce as it is.")
    local live = status.frame or {}
    if type(live.StepsPerSecond) == "number" and live.StepsPerSecond > 0 then
        text(string.format("Now: %.2f steps a second, %.0f %% of the bounce is sent.", live.StepsPerSecond, (live.CadenceFactor or 1) * 100))
    end
    defaults("cadence", {"HeaveCadenceEnable", "HeaveCadenceStart", "HeaveCadenceFull", "HeaveCadenceMin"})
end

local function jumps()
    text("Lift-offs and landings are sent up to the heave limit of the Bounce group.")
    text("This scales that limit down for lift-off and for small jumps. Nothing gets harder.")
    check("Scale lift-offs and landings", "JumpScaleEnable")
    slider(general, "Lift-off share", "JumpLiftOffShare")
    text("Higher: lift-off kicks harder. Lower: softer. 1 is the full limit.")
    slider(general, "Share for the smallest landing", "JumpLandingMinShare")
    text("Higher: small hops land harder. Lower: softer.")
    slider(general, "Fall speed for a full landing (m/s)", "JumpLandingFullSpeed", "%.0f")
    text("Higher: only very fast falls land at full strength. Lower: more landings do.")
    local live = status.frame or {}
    if live.Airborne == 1 or (type(live.JumpShare) == "number" and live.JumpShare < 0.999) then
        text(string.format("Now: fell at up to %.0f m/s, %.0f %% of the heave limit.", live.FallSpeedMps or 0, (live.JumpShare or 1) * 100))
    end
    defaults("jumps", {"JumpScaleEnable", "JumpLiftOffShare", "JumpLandingMinShare", "JumpLandingFullSpeed"})
end

local function this_mech()
    if status.chassis == "" then
        text("Enter a mech to set values for its chassis.")
        return
    end
    local own = chassis.draft.HeaveComfortG ~= nil or chassis.draft.HeaveGain ~= nil
    if not own then
        text(status.chassis .. " uses the general bounce values.")
        if imgui.button("Give " .. status.chassis .. " its own values") then
            chassis.draft.HeaveComfortG = general.draft.HeaveComfortG
            chassis.draft.HeaveGain = general.draft.HeaveGain
            chassis.ready.HeaveComfortG = general.draft.HeaveComfortG
            chassis.ready.HeaveGain = general.draft.HeaveGain
        end
        return
    end
    text("These values apply to every " .. status.chassis .. " and replace the general ones.")
    if chassis.draft.HeaveComfortG ~= nil then slider(chassis, "Comfort level (G)##chassis", "HeaveComfortG") end
    if chassis.draft.HeaveGain ~= nil then slider(chassis, "Heave gain##chassis", "HeaveGain") end
    if imgui.button("Remove the values of " .. status.chassis) then
        chassis = new_store()
        send("clear_chassis")
    end
end

local smoothing_keys = {"PositionSmoothingHz", "VelocitySmoothingHz", "AccelerationSmoothingHz", "AngularSmoothingHz"}
local function smoothing()
    text("Higher: motion reacts faster with more jitter. Lower: smoother but slower.")
    slider(general, "Position (Hz)", "PositionSmoothingHz", "%.1f")
    slider(general, "Velocity (Hz)", "VelocitySmoothingHz", "%.1f")
    slider(general, "Acceleration (Hz)", "AccelerationSmoothingHz", "%.1f")
    slider(general, "Rotation (Hz)", "AngularSmoothingHz", "%.1f")
    defaults("smoothing", smoothing_keys)
end

local function jets_and_masc()
    check("Engine Vibrations effect (jump jets, MASC, power)", "HapticEngineEnable")
    text("Vibration levels: higher is faster and smoother, lower is slower and rougher.")
    slider(general, "Jump jets firing", "JumpJetLevel")
    slider(general, "Jump jets warming up", "JumpJetWarmupLevel")
    check("Vibration while MASC is past its warning point", "MascVibrationEnable")
    slider(general, "MASC at the warning point", "MascVibrationStartLevel")
    slider(general, "MASC at the damage point", "MascVibrationDamageLevel")
    check("Gear Change effect when MASC switches", "HapticGearEnable")
    check("ABS warning taps before MASC damage", "MascWarningAbsEnable")
    slider(general, "First warning taps per second", "MascWarningAbsMinHz", "%.1f")
    slider(general, "Taps per second at the damage point", "MascWarningAbsMaxHz", "%.1f")
    defaults("jets", {"HapticEngineEnable", "JumpJetLevel", "JumpJetWarmupLevel", "MascVibrationEnable",
        "MascVibrationStartLevel", "MascVibrationDamageLevel", "HapticGearEnable", "MascWarningAbsEnable",
        "MascWarningAbsMinHz", "MascWarningAbsMaxHz"})
end

local function power()
    if not status.shaker then text("No MechShaker events found. These effects need MechWarriorVR's bridge.") end
    check("Vibration on power-up and shutdown", "PowerVibrationEnable")
    text("Vibration levels: higher is faster and smoother, lower is slower and rougher.")
    slider(general, "Power-up: first level", "PowerUpStartLevel")
    slider(general, "Power-up: last level", "PowerUpEndLevel")
    slider(general, "Shutdown: first level", "PowerDownStartLevel")
    slider(general, "Shutdown: last level", "PowerDownEndLevel")
    slider(general, "Mission start (seconds)", "PowerInitSeconds", "%.1f")
    slider(general, "Power-up (seconds)", "PowerUpSeconds", "%.1f")
    slider(general, "Shutdown (seconds)", "PowerDownSeconds", "%.1f")
    defaults("power", {"PowerVibrationEnable", "PowerUpStartLevel", "PowerUpEndLevel", "PowerDownStartLevel",
        "PowerDownEndLevel", "PowerInitSeconds", "PowerUpSeconds", "PowerDownSeconds"})
end

local function footsteps()
    local from_animation = (status.frame or {}).StepsKnown == 1
    if status.chassis ~= "" then
        if from_animation then text("The plugin reads each foot from the animation of the mech.")
        elseif status.shaker then text("The animation cannot be read. The feet alternate with each MechShaker footstep.")
        else text("No footsteps available: neither the animation nor MechShaker events can be read.") end
    end
    text("Each step thumps the left or the right side of the platform.")
    text("Switch on the Suspension effect in the SimHub profile to feel it.")
    check("Thump on each footstep", "StompEnable")
    text("Strength by weight class. Higher: a harder stomp. Lower: a softer one.")
    slider(general, "Light", "StompLightStrength")
    slider(general, "Medium", "StompMediumStrength")
    slider(general, "Heavy", "StompHeavyStrength")
    slider(general, "Assault", "StompAssaultStrength")
    if status.chassis ~= "" and status.weight ~= "" then text("This mech is " .. status.weight .. ".") end
    defaults("stomps", {"StompEnable", "StompLightStrength", "StompMediumStrength", "StompHeavyStrength", "StompAssaultStrength"})
end

local function part_destruction()
    if not status.shaker then text("No MechShaker events found. These effects need MechWarriorVR's bridge.") end
    check("Effects when a part or the mech is destroyed", "PartDestructionEnable")
    check("Vibration burst with each kick", "PartVibrationEnable")
    text("A lost part tilts the platform towards that side for a moment.")
    text("A destroyed mech only vibrates: its fall is already in the motion.")
    slider(general, "Kick strength", "PartKickStrength")
    text("Higher: every kick tilts further. Lower: less. Start low.")
    text("Share of the full kick for each kind of part:")
    slider(general, "Arm", "PartArmFactor")
    slider(general, "Leg", "PartLegFactor")
    slider(general, "Side torso", "PartSideTorsoFactor")
    slider(general, "Head and mech destroyed", "PartCoreFactor")
    defaults("parts", {"PartDestructionEnable", "PartVibrationEnable", "PartKickStrength", "PartArmFactor",
        "PartLegFactor", "PartSideTorsoFactor", "PartCoreFactor"})
end

local function test_button(label, effect)
    if imgui.button(label .. "##test_" .. effect) then send("test", {effect = effect}) end
end
local function tests()
    text("Each button plays one effect. Sit in a mech in a mission, and stand still.")
    text("The platform moves when you press a button. Start with a low kick strength.")
    heading("Part destroyed")
    test_button("Left arm", "left_arm")
    imgui.same_line()
    test_button("Right arm", "right_arm")
    test_button("Left leg", "left_leg")
    imgui.same_line()
    test_button("Right leg", "right_leg")
    test_button("Left torso, hit from the front", "left_torso")
    imgui.same_line()
    test_button("Right torso, hit from the front", "right_torso")
    test_button("Left torso, hit from the rear", "left_torso_rear")
    imgui.same_line()
    test_button("Right torso, hit from the rear", "right_torso_rear")
    test_button("Head", "head")
    heading("Mech destroyed (vibration only)")
    test_button("Explosion", "mech_destroyed")
    imgui.same_line()
    test_button("Ejection", "ejection")
    imgui.same_line()
    test_button("Part off the wreck", "wreck")
    heading("Power")
    test_button("Power-up", "power_up")
    imgui.same_line()
    test_button("Shutdown", "power_down")
    heading("MASC and jump jets")
    test_button("Gear kick", "gear")
    imgui.same_line()
    test_button("MASC vibration", "masc")
    imgui.same_line()
    test_button("Warning taps", "abs")
    imgui.same_line()
    test_button("Jump jets", "jets")
    heading("Footsteps")
    text("These need speed: SimHub plays suspension effects only while the mech moves.")
    test_button("Left foot", "stomp_left")
    imgui.same_line()
    test_button("Right foot", "stomp_right")
    imgui.same_line()
    test_button("Both feet", "stomp_both")
end

local jet_states = {[0] = "off", [1] = "warming up", [2] = "firing", [3] = "cooling down"}
local reader_states = {
    ["ok"] = "reading the mech",
    ["no pawn"] = "no player character yet",
    ["pawn is not a mech"] = "the player is not in a mech",
}
local function number(value, format) return type(value) == "number" and string.format(format, value) or "-" end
local function yes(value) return (value == true or value == 1) and "yes" or "no" end
local function line(label, value) imgui.text(label .. ": " .. tostring(value)) end
local function telemetry()
    last_telemetry = frame
    local f, s = status.frame or {}, status.simhub or {}

    heading("Mech reported to SimHub")
    if status.chassis == "" then
        line("Mech", "none")
    else
        line("Vehicle name sent to SimHub", status.vehicle ~= "" and status.vehicle or "not chosen yet")
        line("Chassis", status.chassis)
        line("Variant", status.variant)
        line("Weight class", status.weight ~= "" and status.weight or "-")
        line("Top speed without MASC", number(status.baseMaxSpeedKmh, "%.1f km/h"))
    end
    line("Game reader", reader_states[status.reader] or status.reader)
    if type(f.TorsoRearHit) == "number" and status.chassis ~= "" then
        local flags = math.floor(f.TorsoRearHit)
        line("Left torso last hit from the", flags % 2 >= 1 and "rear" or "front")
        line("Right torso last hit from the", flags % 4 >= 2 and "rear" or "front")
    end
    if f.DeathKnown == 1 then
        local causes = {}
        local flags = type(f.DeathCause) == "number" and math.floor(f.DeathCause) or 0
        if flags % 4 >= 2 then causes[#causes + 1] = "cored" end
        if flags % 8 >= 4 then causes[#causes + 1] = "legged" end
        if flags % 16 >= 8 then causes[#causes + 1] = "no pilot" end
        line("Mech destroyed", f.MechDead == 1 and ("yes" .. (#causes > 0 and (", " .. table.concat(causes, ", ")) or "")) or "no")
    end

    heading("Connection")
    line("SimHub output", s.enabled and ("on, to " .. tostring(s.address)) or "off")
    line("Packets sent", number(s.packets, "%.0f"))
    line("Motion output active", yes(f.OutputActive))
    line("Game paused", yes(f.Paused))
    line("Power effects (MechShaker events)", status.shaker and "available" or "not found")

    heading("Speed")
    line("Speed from cockpit motion", number(f.SpeedKmh, "%.1f km/h"))
    line("Ground speed", number(f.GroundSpeedKmh, "%.1f km/h"))
    line("Speed reported by the game", number(f.GameSpeedKmh, "%.1f km/h"))
    line("Top speed now", number(f.MaxSpeedKmh, "%.1f km/h"))
    line("Throttle", number(f.Throttle, "%.2f"))

    heading("Angles and rotation")
    line("Pitch", number(f.PitchDegrees, "%.1f deg"))
    line("Roll", number(f.RollDegrees, "%.1f deg"))
    line("Yaw", number(f.YawDegrees, "%.1f deg"))
    line("Pitch rate", number(type(f.PitchSpeed) == "number" and f.PitchSpeed * 57.2958 or nil, "%.1f deg/s"))
    line("Roll rate", number(type(f.RollSpeed) == "number" and f.RollSpeed * 57.2958 or nil, "%.1f deg/s"))
    line("Yaw rate", number(type(f.YawSpeed) == "number" and f.YawSpeed * 57.2958 or nil, "%.1f deg/s"))

    heading("Forces (m/s2)")
    line("Heave, up and down", number(f.LocalAccelerationY, "%.2f"))
    line("Surge, forward and back", number(f.LocalAccelerationZ, "%.2f"))
    line("Sway, left and right", number(f.LocalAccelerationX, "%.2f"))

    heading("Comfort cap")
    line("Bounce data for this chassis", yes(f.GaitKnown))
    line("Bounce expected at this speed", number(f.BouncePeakG, "%.2f G"))
    line("Share of the bounce that is sent", number(type(f.HeaveFactor) == "number" and f.HeaveFactor * 100 or nil, "%.0f %%"))
    line("Safety net", number(type(f.SafetyGain) == "number" and f.SafetyGain * 100 or nil, "%.0f %%"))
    line("Steps per second", number(f.StepsPerSecond, "%.2f"))
    line("Share left by the pace factor", number(type(f.CadenceFactor) == "number" and f.CadenceFactor * 100 or nil, "%.0f %%"))
    line("In the air", yes(f.Airborne))
    line("Fastest fall of this jump", number(f.FallSpeedMps, "%.1f m/s"))
    line("Share of the heave limit in force", number(type(f.JumpShare) == "number" and f.JumpShare * 100 or nil, "%.0f %%"))

    heading("Effects sent to SimHub")
    line("Gear (2 while MASC runs)", number(s.gear, "%.0f"))
    line("Engine RPM", number(s.rpm, "%.0f") .. " of " .. number(s.maxRpm, "%.0f"))
    line("ABS warning tap", yes(s.abs))

    heading("MASC, jump jets and heat")
    line("MASC fitted", yes(f.MascInstalled))
    line("MASC running", yes(f.MascEngaged))
    line("MASC gauge", number(f.MascGauge, "%.2f") .. "  (warning " .. number(f.MascWarningPoint, "%.2f")
        .. ", damage " .. number(f.MascDamagePoint, "%.2f") .. ")")
    line("Jump jets fitted", yes(f.JumpJetsInstalled))
    line("Jump jets", jet_states[f.JumpJetState] or "-")
    line("Heat", number(type(f.HeatPercent) == "number" and f.HeatPercent * 100 or nil, "%.0f %%"))
end

local function group(label, draw)
    if imgui.tree_node(label) then
        draw()
        imgui.tree_pop()
    end
end

uevr.sdk.callbacks.on_draw_ui(function()
    if not imgui.tree_node("MW5 Motion") then return end
    last_drawn = frame
    if not status then
        text(error_text or "Waiting for the MW5 Motion plugin.")
        text("The panel needs the MW5Motion.dll of the same release and a recent UEVR version.")
        if imgui.button("Connect again") then send("get") end
        imgui.tree_pop()
        return
    end
    text("MW5 Motion " .. tostring(status.version))
    if status.chassis == "" then
        text("Mech: none")
    else
        text("Mech: " .. status.chassis .. " " .. status.variant)
        if status.vehicle ~= "" then text("SimHub vehicle name: " .. status.vehicle) end
        if status.cap ~= "" then text("Running bounce: " .. status.cap) end
    end
    if error_text then imgui.text_colored(error_text, 0xFF70BCFF) end
    text("Motion platforms can injure people. Change values in small steps.")
    text("A slider applies when you release it. Changes are saved to mw5_motion.cfg.")
    group("Bounce", bounce)
    group("Jumps and landings", jumps)
    local mech_label = status.chassis == "" and "This mech" or ("This mech: " .. status.chassis)
    group(mech_label .. "###thismech", this_mech)
    group("Smoothing", smoothing)
    group("Jump jets and MASC", jets_and_masc)
    group("Power-up and shutdown", power)
    group("Footsteps", footsteps)
    group("Part destruction", part_destruction)
    group("Test effects", tests)
    group("Telemetry", telemetry)
    if imgui.button("Read mw5_motion.cfg again") then
        general, chassis = new_store(), new_store()
        send("reload")
    end
    imgui.tree_pop()
end)
