/*
 * Vulkan set-up of the native renderer: instance, Metal surface, device and swapchain.
 * MoltenVK implements Vulkan on Metal; the Vulkan loader finds it at run time.
 */

#include "render_internal.h"

#include <string.h>

bool chiaki_render_vk_init(ChiakiRenderVk *vk, pl_log log, ChiakiLog *clog, void *metal_layer)
{
	memset(vk, 0, sizeof(*vk));

	/* The instance extensions that the Vulkan path of the old frontend logs on macOS. Surface
	 * and Metal surface are required for a window; the others are optional, so that one missing
	 * extension does not stop the renderer. */
	const char *required_exts[] = {
		VK_KHR_SURFACE_EXTENSION_NAME,
		VK_EXT_METAL_SURFACE_EXTENSION_NAME,
	};
	const char *opt_exts[] = {
		VK_KHR_PORTABILITY_ENUMERATION_EXTENSION_NAME,
		VK_EXT_SWAPCHAIN_COLOR_SPACE_EXTENSION_NAME,
		VK_KHR_GET_SURFACE_CAPABILITIES_2_EXTENSION_NAME,
		VK_EXT_SURFACE_MAINTENANCE_1_EXTENSION_NAME,
		VK_EXT_HDR_METADATA_EXTENSION_NAME,
	};
	struct pl_vk_inst_params inst_params = {
		.extensions = metal_layer ? required_exts : NULL,
		.num_extensions = metal_layer ? (int)(sizeof(required_exts) / sizeof(required_exts[0])) : 0,
		.opt_extensions = opt_exts,
		.num_opt_extensions = (int)(sizeof(opt_exts) / sizeof(opt_exts[0])),
	};
	vk->inst = pl_vk_inst_create(log, &inst_params);
	if(!vk->inst)
	{
		CHIAKI_LOGE(clog, "Renderer: failed to create the Vulkan instance");
		return false;
	}

	vk->destroy_surface = (PFN_vkDestroySurfaceKHR)vk->inst->get_proc_addr(vk->inst->instance, "vkDestroySurfaceKHR");

	if(metal_layer)
	{
		vk->create_metal_surface = (PFN_vkCreateMetalSurfaceEXT)vk->inst->get_proc_addr(
			vk->inst->instance, "vkCreateMetalSurfaceEXT");
		if(!vk->create_metal_surface || !vk->destroy_surface)
		{
			CHIAKI_LOGE(clog, "Renderer: vkCreateMetalSurfaceEXT or vkDestroySurfaceKHR is missing");
			chiaki_render_vk_fini(vk);
			return false;
		}
		VkMetalSurfaceCreateInfoEXT surface_info = {
			.sType = VK_STRUCTURE_TYPE_METAL_SURFACE_CREATE_INFO_EXT,
			.pLayer = (const CAMetalLayer *)metal_layer,
		};
		VkResult err = vk->create_metal_surface(vk->inst->instance, &surface_info, NULL, &vk->surface);
		if(err != VK_SUCCESS)
		{
			CHIAKI_LOGE(clog, "Renderer: failed to create the Metal surface (VkResult %d)", (int)err);
			vk->surface = VK_NULL_HANDLE;
			chiaki_render_vk_fini(vk);
			return false;
		}
	}

	/* Same optional device extensions and extra video decode capability as the old frontend's Vulkan init.
	 * MoltenVK has no video decode support; libplacebo skips what is missing. */
	const char *opt_dev_exts[] = {
		VK_KHR_VIDEO_QUEUE_EXTENSION_NAME,
		VK_KHR_VIDEO_DECODE_QUEUE_EXTENSION_NAME,
		VK_KHR_VIDEO_DECODE_H264_EXTENSION_NAME,
		VK_KHR_VIDEO_DECODE_H265_EXTENSION_NAME,
	};
	struct pl_vulkan_params vulkan_params = {
		.instance = vk->inst->instance,
		.get_proc_addr = vk->inst->get_proc_addr,
		.surface = vk->surface,
		.allow_software = true,
		PL_VULKAN_DEFAULTS
		.extra_queues = VK_QUEUE_VIDEO_DECODE_BIT_KHR,
		.opt_extensions = opt_dev_exts,
		.num_opt_extensions = (int)(sizeof(opt_dev_exts) / sizeof(opt_dev_exts[0])),
	};
	vk->vulkan = pl_vulkan_create(log, &vulkan_params);
	if(!vk->vulkan)
	{
		CHIAKI_LOGE(clog, "Renderer: failed to create the Vulkan device");
		chiaki_render_vk_fini(vk);
		return false;
	}
	return true;
}

bool chiaki_render_vk_create_swapchain(ChiakiRenderVk *vk, ChiakiLog *log, bool vsync)
{
	if(vk->swapchain)
		return true;
	if(!vk->vulkan || vk->surface == VK_NULL_HANDLE)
		return false;

	/* One frame in flight, for the lowest latency (as the old frontend). */
	struct pl_vulkan_swapchain_params params = {
		.surface = vk->surface,
		.present_mode = vsync ? VK_PRESENT_MODE_FIFO_KHR : VK_PRESENT_MODE_IMMEDIATE_KHR,
		.swapchain_depth = 1,
	};
	vk->swapchain = pl_vulkan_create_swapchain(vk->vulkan, &params);
	vk->swapchain_vsync = vsync;
	if(!vk->swapchain && !vsync)
	{
		CHIAKI_LOGW(log, "Renderer: immediate present mode is not supported, falling back to FIFO");
		params.present_mode = VK_PRESENT_MODE_FIFO_KHR;
		vk->swapchain = pl_vulkan_create_swapchain(vk->vulkan, &params);
		vk->swapchain_vsync = true;
	}
	CHIAKI_LOGI(log, "Renderer: swapchain_create vsync_setting=%d selected_mode=%s created=%d",
		vsync ? 1 : 0, vk->swapchain_vsync ? "FIFO" : "IMMEDIATE", vk->swapchain ? 1 : 0);
	vk->swapchain_w = 0;
	vk->swapchain_h = 0;
	return vk->swapchain != NULL;
}

void chiaki_render_vk_destroy_swapchain(ChiakiRenderVk *vk)
{
	if(vk->swapchain)
		pl_swapchain_destroy(&vk->swapchain);
	vk->swapchain_w = 0;
	vk->swapchain_h = 0;
}

bool chiaki_render_vk_resize_swapchain(ChiakiRenderVk *vk, int *w, int *h)
{
	if(!vk->swapchain)
		return false;
	bool ok = pl_swapchain_resize(vk->swapchain, w, h);
	vk->swapchain_w = *w;
	vk->swapchain_h = *h;
	return ok;
}

void chiaki_render_vk_fini(ChiakiRenderVk *vk)
{
	chiaki_render_vk_destroy_swapchain(vk);
	if(vk->vulkan)
		pl_vulkan_destroy(&vk->vulkan);
	if(vk->surface != VK_NULL_HANDLE && vk->inst && vk->destroy_surface)
		vk->destroy_surface(vk->inst->instance, vk->surface, NULL);
	vk->surface = VK_NULL_HANDLE;
	if(vk->inst)
		pl_vk_inst_destroy(&vk->inst);
}
