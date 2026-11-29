-- Simulate a pre-existing customised shared rate in the old save only.
if mods.pyColdChainLogistics == "1.0.2" then
    data.raw["int-setting"]["fridge-freeze-rate"].default_value = 7
end
