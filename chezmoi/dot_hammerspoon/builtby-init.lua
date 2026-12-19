require('hs.ipc')
hs.window.animationDuration = 0
local appToggle = require('modules.app_toggle')
local windowLeader = require('modules.window_leader')
hyper = { 'ctrl', 'alt', 'cmd', 'shift' }
hs.hotkey.bind(hyper, 'r', hs.reload)
appToggle.bind(hyper, {
  { key = '\\', bundle = 'com.superlogical.rex' },
  { key = 'h', bundle = 'net.imput.helium' },
})
windowLeader.start()
hs.alert.show('Hammerspoon loaded')
