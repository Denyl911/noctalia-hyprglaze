-- Minimal nested Hyprland config for tests/e2e.sh: one 800x600 output, no
-- chrome, no animations (the daemon only needs a surface and the Lua state).

hl.config({
  general = { gaps_in = 0, gaps_out = 0, border_size = 0, layout = "dwindle" },
  decoration = {
    rounding = 0,
    active_opacity = 1.0,
    inactive_opacity = 1.0,
    dim_inactive = false,
    shadow = { enabled = false },
    blur = { enabled = false },
  },
  animations = { enabled = true },
  misc = {
    background_color = "rgb(101010)",
    disable_hyprland_logo = true,
    disable_splash_rendering = true,
    disable_autoreload = true,
    force_default_wallpaper = 0,
  },
  debug = { vfr = false, damage_tracking = 0 },
  input = { kb_layout = "us" },
  cursor = { no_hardware_cursors = true },
  xwayland = { enabled = false },
  render = { cm_enabled = false },
  ecosystem = { enforce_permissions = false, no_update_news = true, no_donation_nag = true },
})

hl.monitor({ output = "WAYLAND-1", mode = "800x600", position = "0x0", scale = 1 })
hl.monitor({ output = "", mode = "preferred", position = "auto", scale = 1 })

hl.bind("SUPER + SHIFT + Q", hl.dsp.exit())