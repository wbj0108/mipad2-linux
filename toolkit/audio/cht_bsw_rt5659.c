// SPDX-License-Identifier: GPL-2.0-only
/*
 * cht_bsw_rt5659.c - ASoC Machine driver for Xiaomi Mi Pad 2 (latte)
 *                     CherryTrail (CHT) with RT5659 codec (10EC5659 @ 0x1B)
 *
 * Modeled on cht_bsw_rt5645.c. Two differences that matter:
 *   - codec DAI is "rt5659-aif1" (rt5659 has aif1/aif2/aif3)
 *   - jack detect API: rt5659_set_jack_detect(component, hs_jack)
 *   - MICBIAS DAPM widgets are named "MICBIAS1"/"MICBIAS2" (not micbias1/2)
 *
 * The CHT ACPI match table (snd-soc-acpi-intel-match.ko) has no 10EC5659
 * entry, so snd_intel_sst_acpi probe fails with -ENODEV and the LPE/DSP
 * never starts.  Rather than rebuilding that module, this driver patches
 * the table at module_init(): the entry whose id is "193C9890"
 * (cht-bsw-max98090, never present on this board) is rewritten to match
 * 10EC5659 and bind to this driver.  The table is exported non-const and
 * sst_acpi_probe() itself mutates mach->pdata/mach_params, so this is safe
 * as long as this module loads before snd-intel-sst-acpi (modprobe.d
 * install hook guarantees it).
 */

#include <linux/module.h>
#include <linux/platform_device.h>
#include <linux/acpi.h>
#include <linux/clk.h>
#include <linux/slab.h>
#include <linux/pm_runtime.h>
#include <linux/workqueue.h>
#include <sound/pcm.h>
#include <sound/pcm_params.h>
#include <sound/soc.h>
#include <sound/jack.h>
#include <sound/soc-acpi.h>

/* exported by snd-soc-acpi-intel-match.ko (CRC verified at load time) */
extern struct snd_soc_acpi_mach snd_soc_acpi_intel_cherrytrail_machines[];

/* jack detect API exported by snd-soc-rt5659.ko */
extern int rt5659_set_jack_detect(struct snd_soc_component *component,
				  struct snd_soc_jack *hs_jack);

#define CHT_PLAT_CLK_3_HZ	19200000
#define CHT_CODEC_DAI1		"rt5659-aif1"

/* rt5659 clock-source enums (anonymous enums in codecs/rt5659.h) */
#define RT5659_SCLK_S_MCLK	0
#define RT5659_SCLK_S_PLL1	1
#define RT5659_SCLK_S_RCCLK	2
#define RT5659_PLL1_S_MCLK	0

#define RT5659_CODEC_NAME	"i2c-10EC5659:01"

struct cht_mc_private {
	struct snd_soc_jack jack;
	struct clk *mclk;
	struct device *sst_dev;
	struct delayed_work sst_pm_work;
};

static void cht_sst_pm_work(struct work_struct *work)
{
	struct cht_mc_private *drv = container_of(to_delayed_work(work),
						  struct cht_mc_private,
						  sst_pm_work);
	struct device *sst_dev = drv->sst_dev;

	if (!sst_dev || pm_runtime_enabled(sst_dev))
		return;

	/* sst_acpi registers this card before its final PM setup. */
	pm_runtime_enable(sst_dev);
	dev_info(sst_dev, "cht-bsw-rt5659: enabled SST runtime PM\n");
}

static int platform_clock_control(struct snd_soc_dapm_widget *w,
		struct snd_kcontrol *k, int event)
{
	struct snd_soc_dapm_context *dapm = w->dapm;
	struct snd_soc_card *card = dapm->card;
	struct snd_soc_dai *codec_dai;
	struct cht_mc_private *ctx = snd_soc_card_get_drvdata(card);
	int ret;

	codec_dai = snd_soc_card_get_codec_dai(card, CHT_CODEC_DAI1);
	if (!codec_dai) {
		dev_err(card->dev, "Codec dai not found; Unable to set platform clock\n");
		return -EIO;
	}

	if (SND_SOC_DAPM_EVENT_ON(event)) {
		ret = clk_prepare_enable(ctx->mclk);
		if (ret < 0) {
			dev_err(card->dev, "could not configure MCLK state\n");
			return ret;
		}
	} else {
		/* switch codec sysclk to internal RC when MCLK is off so
		 * jack detection keeps working at idle */
		ret = snd_soc_dai_set_sysclk(codec_dai, RT5659_SCLK_S_RCCLK,
					48000 * 512, SND_SOC_CLOCK_IN);
		if (ret < 0) {
			dev_err(card->dev, "can't set codec sysclk: %d\n", ret);
			return ret;
		}

		clk_disable_unprepare(ctx->mclk);
	}

	return 0;
}

static const struct snd_soc_dapm_widget cht_dapm_widgets[] = {
	SND_SOC_DAPM_HP("Headphone", NULL),
	SND_SOC_DAPM_MIC("Headset Mic", NULL),
	SND_SOC_DAPM_MIC("Int Mic", NULL),
	SND_SOC_DAPM_MIC("Int Analog Mic", NULL),
	SND_SOC_DAPM_SPK("Ext Spk", NULL),
	SND_SOC_DAPM_SUPPLY("Platform Clock", SND_SOC_NOPM, 0, 0,
			platform_clock_control,
			SND_SOC_DAPM_PRE_PMU | SND_SOC_DAPM_POST_PMD),
};

static const struct snd_soc_dapm_route cht_rt5659_audio_map[] = {
	{"IN1P", NULL, "Headset Mic"},
	{"IN1N", NULL, "Headset Mic"},
	{"DMIC L1", NULL, "Int Mic"},
	{"DMIC R1", NULL, "Int Mic"},
	{"IN2P", NULL, "Int Analog Mic"},
	{"IN2N", NULL, "Int Analog Mic"},
	{"Headphone", NULL, "HPOL"},
	{"Headphone", NULL, "HPOR"},
	{"Ext Spk", NULL, "SPOL"},
	{"Ext Spk", NULL, "SPOR"},
	{"Headphone", NULL, "Platform Clock"},
	{"Headset Mic", NULL, "Platform Clock"},
	{"Int Mic", NULL, "Platform Clock"},
	{"Int Analog Mic", NULL, "Platform Clock"},
	{"Int Analog Mic", NULL, "MICBIAS1"},
	{"Int Analog Mic", NULL, "MICBIAS2"},
	{"Ext Spk", NULL, "Platform Clock"},
};

static const struct snd_soc_dapm_route cht_rt5659_ssp2_aif1_map[] = {
	/* Bridge the SST media FE to the SSP2 BE for component-based DPCM. */
	{"codec_out0", NULL, "media1_in"},
	{"codec_out1", NULL, "media1_in"},
	{"AIF1 Playback", NULL, "ssp2 Tx"},
	{"ssp2 Tx", NULL, "codec_out0"},
	{"ssp2 Tx", NULL, "codec_out1"},
	{"codec_in0", NULL, "ssp2 Rx" },
	{"codec_in1", NULL, "ssp2 Rx" },
	{"ssp2 Rx", NULL, "AIF1 Capture"},
};

static const struct snd_kcontrol_new cht_mc_controls[] = {
	SOC_DAPM_PIN_SWITCH("Headphone"),
	SOC_DAPM_PIN_SWITCH("Headset Mic"),
	SOC_DAPM_PIN_SWITCH("Int Mic"),
	SOC_DAPM_PIN_SWITCH("Int Analog Mic"),
	SOC_DAPM_PIN_SWITCH("Ext Spk"),
};

static struct snd_soc_jack_pin cht_bsw_jack_pins[] = {
	{
		.pin	= "Headphone",
		.mask	= SND_JACK_HEADPHONE,
	},
	{
		.pin	= "Headset Mic",
		.mask	= SND_JACK_MICROPHONE,
	},
};

static int cht_aif1_hw_params(struct snd_pcm_substream *substream,
			     struct snd_pcm_hw_params *params)
{
	struct snd_soc_pcm_runtime *rtd = snd_soc_substream_to_rtd(substream);
	struct snd_soc_dai *codec_dai = snd_soc_rtd_to_codec(rtd, 0);
	int ret;

	/* PLL source = 19.2MHz platform clock (MCLK), target = rate * 512 */
	ret = snd_soc_dai_set_pll(codec_dai, 0, RT5659_PLL1_S_MCLK,
				  CHT_PLAT_CLK_3_HZ, params_rate(params) * 512);
	if (ret < 0) {
		dev_err(rtd->dev, "can't set codec pll: %d\n", ret);
		return ret;
	}

	ret = snd_soc_dai_set_sysclk(codec_dai, RT5659_SCLK_S_PLL1,
				params_rate(params) * 512, SND_SOC_CLOCK_IN);
	if (ret < 0) {
		dev_err(rtd->dev, "can't set codec sysclk: %d\n", ret);
		return ret;
	}

	return 0;
}

static int cht_codec_init(struct snd_soc_pcm_runtime *runtime)
{
	struct snd_soc_card *card = runtime->card;
	struct cht_mc_private *ctx = snd_soc_card_get_drvdata(runtime->card);
	struct snd_soc_component *component = snd_soc_rtd_to_codec(runtime, 0)->component;
	int ret;

	ret = snd_soc_dapm_add_routes(&card->dapm,
				cht_rt5659_ssp2_aif1_map,
				ARRAY_SIZE(cht_rt5659_ssp2_aif1_map));
	if (ret)
		return ret;

	ret = snd_soc_card_jack_new_pins(runtime->card, "Headset",
					 SND_JACK_HEADPHONE | SND_JACK_MICROPHONE,
					 &ctx->jack, cht_bsw_jack_pins,
					 ARRAY_SIZE(cht_bsw_jack_pins));
	if (ret) {
		dev_err(runtime->dev, "Headset jack creation failed %d\n", ret);
		return ret;
	}

	/* rt5659 exports only this jack API (no button jack) */
	rt5659_set_jack_detect(component, &ctx->jack);

	/*
	 * Firmware may have left MCLK enabled at boot; to change the rate
	 * we must first disable it, which requires it to be enabled.
	 */
	ret = clk_prepare_enable(ctx->mclk);
	if (!ret)
		clk_disable_unprepare(ctx->mclk);

	ret = clk_set_rate(ctx->mclk, CHT_PLAT_CLK_3_HZ);

	if (ret)
		dev_err(runtime->dev, "unable to set MCLK rate\n");

	return ret;
}

static int cht_codec_fixup(struct snd_soc_pcm_runtime *rtd,
			    struct snd_pcm_hw_params *params)
{
	int ret;
	struct snd_interval *rate = hw_param_interval(params,
			SNDRV_PCM_HW_PARAM_RATE);
	struct snd_interval *channels = hw_param_interval(params,
						SNDRV_PCM_HW_PARAM_CHANNELS);

	/* The DSP converts the FE rate to 48k, stereo, 24 bits */
	rate->min = rate->max = 48000;
	channels->min = channels->max = 2;

	/* SSP2: TDM 4 slots, 24 bit (same as CHT+RT5645) */
	params_set_format(params, SNDRV_PCM_FORMAT_S24_LE);

	ret = snd_soc_dai_set_fmt(snd_soc_rtd_to_codec(rtd, 0),
				SND_SOC_DAIFMT_DSP_B |
				SND_SOC_DAIFMT_IB_NF |
				SND_SOC_DAIFMT_BC_FC);
	if (ret < 0) {
		dev_err(rtd->dev, "can't set format to TDM %d\n", ret);
		return ret;
	}

	ret = snd_soc_dai_set_tdm_slot(snd_soc_rtd_to_codec(rtd, 0),
					0xF, 0xF, 4, 24);
	if (ret < 0) {
		dev_err(rtd->dev, "can't set codec TDM slot %d\n", ret);
		return ret;
	}
	return 0;
}

static int cht_aif1_startup(struct snd_pcm_substream *substream)
{
	return snd_pcm_hw_constraint_single(substream->runtime,
			SNDRV_PCM_HW_PARAM_RATE, 48000);
}

static const struct snd_soc_ops cht_aif1_ops = {
	.startup = cht_aif1_startup,
};

static const struct snd_soc_ops cht_be_ssp2_ops = {
	.hw_params = cht_aif1_hw_params,
};

SND_SOC_DAILINK_DEF(dummy,
	DAILINK_COMP_ARRAY(COMP_DUMMY()));

SND_SOC_DAILINK_DEF(media,
	DAILINK_COMP_ARRAY(COMP_CPU("media-cpu-dai")));

SND_SOC_DAILINK_DEF(deepbuffer,
	DAILINK_COMP_ARRAY(COMP_CPU("deepbuffer-cpu-dai")));

SND_SOC_DAILINK_DEF(ssp2_port,
	DAILINK_COMP_ARRAY(COMP_CPU("ssp2-port")));

SND_SOC_DAILINK_DEF(ssp2_codec,
	DAILINK_COMP_ARRAY(COMP_CODEC(RT5659_CODEC_NAME, "rt5659-aif1")));

SND_SOC_DAILINK_DEF(platform,
	DAILINK_COMP_ARRAY(COMP_PLATFORM("sst-mfld-platform")));

static struct snd_soc_dai_link cht_dailink[] = {
	{
		.name = "Audio Port",
		.stream_name = "Audio",
		.nonatomic = true,
		.dynamic = 1,
		.dpcm_playback = 1,
		.dpcm_capture = 1,
		.ops = &cht_aif1_ops,
		SND_SOC_DAILINK_REG(media, dummy, platform),
	},
	{
		.name = "Deep-Buffer Audio Port",
		.stream_name = "Deep-Buffer Audio",
		.nonatomic = true,
		.dynamic = 1,
		.dpcm_playback = 1,
		.ops = &cht_aif1_ops,
		SND_SOC_DAILINK_REG(deepbuffer, dummy, platform),
	},
	/* CODEC<->CODEC link */
	{
		.name = "SSP2-Codec",
		.id = 0,
		.no_pcm = 1,
		.init = cht_codec_init,
		.be_hw_params_fixup = cht_codec_fixup,
		.dpcm_playback = 1,
		.dpcm_capture = 1,
		.ops = &cht_be_ssp2_ops,
		SND_SOC_DAILINK_REG(ssp2_port, ssp2_codec, platform),
	},
};

static struct snd_soc_card snd_soc_card_chtrt5659 = {
	.owner = THIS_MODULE,
	.name = "chtrt5659",
	.dai_link = cht_dailink,
	.num_links = ARRAY_SIZE(cht_dailink),
	.dapm_widgets = cht_dapm_widgets,
	.num_dapm_widgets = ARRAY_SIZE(cht_dapm_widgets),
	.dapm_routes = cht_rt5659_audio_map,
	.num_dapm_routes = ARRAY_SIZE(cht_rt5659_audio_map),
	.controls = cht_mc_controls,
	.num_controls = ARRAY_SIZE(cht_mc_controls),
};

static int snd_cht_mc_probe(struct platform_device *pdev)
{
	struct snd_soc_card *card = &snd_soc_card_chtrt5659;
	struct cht_mc_private *drv;
	int ret;

	drv = devm_kzalloc(&pdev->dev, sizeof(*drv), GFP_KERNEL);
	if (!drv)
		return -ENOMEM;

	card->dev = &pdev->dev;

	drv->mclk = devm_clk_get(&pdev->dev, "pmc_plt_clk_3");
	if (IS_ERR(drv->mclk)) {
		dev_err(&pdev->dev, "Failed to get MCLK: %ld\n",
			PTR_ERR(drv->mclk));
		return PTR_ERR(drv->mclk);
	}

	drv->sst_dev = pdev->dev.parent;
	INIT_DELAYED_WORK(&drv->sst_pm_work, cht_sst_pm_work);
	snd_soc_card_set_drvdata(card, drv);

	ret = devm_snd_soc_register_card(&pdev->dev, card);
	if (ret) {
		dev_err(&pdev->dev,
			"snd_soc_register_card failed %d\n", ret);
		return ret;
	}
	platform_set_drvdata(pdev, card);
	schedule_delayed_work(&drv->sst_pm_work, msecs_to_jiffies(500));
	return 0;
}

static int snd_cht_mc_remove(struct platform_device *pdev)
{
	struct snd_soc_card *card = platform_get_drvdata(pdev);
	struct cht_mc_private *drv = snd_soc_card_get_drvdata(card);

	cancel_delayed_work_sync(&drv->sst_pm_work);
	return 0;
}

static struct platform_driver snd_cht_mc_driver = {
	.driver = {
		.name = "cht-bsw-rt5659",
	},
	.probe = snd_cht_mc_probe,
	.remove = snd_cht_mc_remove,
};

static struct snd_soc_acpi_codecs cht_rt5659_codecs = {
	.num_codecs = 1,
	.codecs = { "10EC5659" },
};

static bool cht_mach_patched;

static int __init cht_bsw_rt5659_init(void)
{
	struct snd_soc_acpi_mach *mach;
	int i;

	/*
	 * Rewrite the stale 193C9890 (max98090) entry in the CHT match
	 * table to select this machine driver for the 10EC5659 codec.
	 * Runs before snd-intel-sst-acpi probes (modprobe.d install hook).
	 */
	for (i = 0, mach = snd_soc_acpi_intel_cherrytrail_machines;
	     i < 16 && (mach->id[0] || mach->comp_ids); i++, mach++) {
		pr_info("cht-bsw-rt5659: table id=%.*s drv=%s comp=%p\n",
			ACPI_ID_LEN, mach->id, mach->drv_name ?: "(null)", mach->comp_ids);
		if (mach->drv_name && !strcmp(mach->drv_name, "cht-bsw-rt5645")) {
			memset(mach->id, 0, ACPI_ID_LEN);
			strscpy(mach->id, "10EC5659", ACPI_ID_LEN);
			mach->comp_ids = &cht_rt5659_codecs;
			mach->drv_name = "cht-bsw-rt5659";
			mach->board = "cht-bsw";
			if (!mach->fw_filename)
				mach->fw_filename = "intel/fw_sst_22a8.bin";
			cht_mach_patched = true;
			break;
		}
	}

	if (!cht_mach_patched)
		pr_warn("cht-bsw-rt5659: cht-bsw-rt5645 entry not found, "
			"match table not patched\n");
	else
		pr_info("cht-bsw-rt5659: patched CHT match entry to 10EC5659\n");

	return platform_driver_register(&snd_cht_mc_driver);
}

static void __exit cht_bsw_rt5659_exit(void)
{
	platform_driver_unregister(&snd_cht_mc_driver);
}

module_init(cht_bsw_rt5659_init);
module_exit(cht_bsw_rt5659_exit);

MODULE_DESCRIPTION("ASoC Intel CHT Machine driver (Xiaomi Mi Pad 2 RT5659)");
MODULE_AUTHOR("Mipad2 toolkit");
MODULE_LICENSE("GPL v2");
MODULE_ALIAS("platform:cht-bsw-rt5659");