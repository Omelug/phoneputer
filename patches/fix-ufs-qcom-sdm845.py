#!/usr/bin/env python3
"""
Fix UFS Qcom driver for SDM845 (enchilada / OnePlus 6).

ABL already powers UFS hardware before U-Boot runs.
clk_set_rate(core_clk_unipro) and clk_enable_bulk stall the UFS bus
and hang scsi scan, so extlinux_boot never finds the system image.

Remove both. Keep clk_get_bulk so ufs_qcom_enable_clks works later
when called by ufs_qcom_setup_clocks(PRE_CHANGE).
"""

import sys

path = sys.argv[1]
with open(path) as f:
    code = f.read()

original = code

# 1. Strip the extra variable declarations (dev, clk, max_freq, rate)
code = code.replace(
    '\tstruct ufs_qcom_priv *priv = dev_get_priv(hba->dev);\n'
    '\tstruct udevice *dev = hba->dev;\n'
    '\tstruct clk clk;\n'
    '\tu32 max_freq;\n'
    '\tlong rate;\n'
    '\tint err;\n',
    '\tstruct ufs_qcom_priv *priv = dev_get_priv(hba->dev);\n'
    '\tint err;\n'
)

# 2. Remove max_freq computation + clk_get_by_name + clk_set_rate block
code = code.replace(
    '\t/* Get maximum frequency for core_clk_unipro from device tree */\n'
    '\tmax_freq = ufs_qcom_get_core_clk_unipro_max_freq(hba);\n'
    '\n'
    '\t/* Get and configure core_clk_unipro */\n'
    '\terr = clk_get_by_name(dev, "core_clk_unipro", &clk);\n'
    '\tif (err) {\n'
    '\t\tdev_err(dev, "Failed to get core_clk_unipro: %d\\n", err);\n'
    '\t\treturn err;\n'
    '\t}\n'
    '\n'
    '\trate = clk_set_rate(&clk, max_freq);\n'
    '\tif (rate < 0) {\n'
    '\t\tdev_err(dev, "Failed to set core_clk_unipro rate to %u Hz: %ld\\n",\n'
    '\t\t\tmax_freq, rate);\n'
    '\t}\n'
    '\n',
    ''
)

# 3. Fix clk_get_bulk to use hba->dev (dev is now removed)
code = code.replace(
    '\t/* Get all clocks */\n'
    '\terr = clk_get_bulk(dev, &priv->clks);\n'
    '\tif (err) {\n'
    '\t\tdev_err(dev, "clk_get_bulk failed: %d\\n", err);\n',
    '\t/* Get all clocks (ABL already powered UFS on SDM845;\n'
    '\t * skip clk_set_rate and early enable which stall the bus) */\n'
    '\terr = clk_get_bulk(hba->dev, &priv->clks);\n'
    '\tif (err) {\n'
    '\t\tdev_err(hba->dev, "clk_get_bulk failed: %d\\n", err);\n'
)

# 4. Remove ufs_qcom_enable_clks block
code = code.replace(
    '\n'
    '\t/* Enable clocks */\n'
    '\terr = ufs_qcom_enable_clks(priv);\n'
    '\tif (err) {\n'
    '\t\tdev_err(dev, "failed to enable clocks: %d\\n", err);\n'
    '\t\tclk_release_bulk(&priv->clks);\n'
    '\t\treturn err;\n'
    '\t}\n',
    ''
)

if code == original:
    print(f"ERROR: {path}: no substitutions matched — check if driver changed", file=sys.stderr)
    sys.exit(1)

with open(path, 'w') as f:
    f.write(code)
print(f"UFS SDM845 fix applied to {path}")
