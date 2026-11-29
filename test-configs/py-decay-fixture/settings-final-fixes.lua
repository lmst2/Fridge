-- CI only: enable the actual Py decay prototypes without changing any
-- shipped startup-setting defaults.
local decay = assert(data.raw["bool-setting"]["py-enable-decay"])
decay.default_value = true
