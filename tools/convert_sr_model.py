# Converts Real-ESRGAN's realesr-animevideov3 (BSD-3-Clause, xinntao/Real-ESRGAN)
# to a Core ML package for on-device anime upscaling. Run in CI on macOS:
#   python tools/convert_sr_model.py Models/AnimeSR.mlpackage
#
# The network (SRVGGNetCompact) is re-declared here so basicsr is not needed.
# Input: 256x256 RGB image (0-255). Output: 1024x1024 RGB image (0-255), 4x.

import sys
import urllib.request

import coremltools as ct
import torch
from torch import nn
from torch.nn import functional as F

WEIGHTS = "https://github.com/xinntao/Real-ESRGAN/releases/download/v0.2.5.0/realesr-animevideov3.pth"
TILE = 256


class SRVGGNetCompact(nn.Module):
    def __init__(self, num_in_ch=3, num_out_ch=3, num_feat=64, num_conv=16, upscale=4):
        super().__init__()
        self.upscale = upscale
        self.body = nn.ModuleList()
        self.body.append(nn.Conv2d(num_in_ch, num_feat, 3, 1, 1))
        self.body.append(nn.PReLU(num_parameters=num_feat))
        for _ in range(num_conv):
            self.body.append(nn.Conv2d(num_feat, num_feat, 3, 1, 1))
            self.body.append(nn.PReLU(num_parameters=num_feat))
        self.body.append(nn.Conv2d(num_feat, num_out_ch * upscale * upscale, 3, 1, 1))
        self.upsampler = nn.PixelShuffle(upscale)

    def forward(self, x):
        out = x
        for layer in self.body:
            out = layer(out)
        out = self.upsampler(out)
        return out + F.interpolate(x, scale_factor=self.upscale, mode="nearest")


class ImageWrapper(nn.Module):
    """0-1 in, 0-255 out, clamped, so Core ML can use image types on both ends."""

    def __init__(self, net):
        super().__init__()
        self.net = net

    def forward(self, x):
        return torch.clamp(self.net(x), 0, 1) * 255.0


def main(out_path):
    path, _ = urllib.request.urlretrieve(WEIGHTS)
    state = torch.load(path, map_location="cpu")
    state = state.get("params", state.get("params_ema", state))
    net = SRVGGNetCompact()
    net.load_state_dict(state, strict=True)
    model = ImageWrapper(net).eval()

    example = torch.rand(1, 3, TILE, TILE)
    traced = torch.jit.trace(model, example)
    mlmodel = ct.convert(
        traced,
        inputs=[ct.ImageType(name="input", shape=example.shape, scale=1 / 255.0, color_layout=ct.colorlayout.RGB)],
        outputs=[ct.ImageType(name="output", color_layout=ct.colorlayout.RGB)],
        minimum_deployment_target=ct.target.iOS17,
        compute_precision=ct.precision.FLOAT16,
        convert_to="mlprogram",
    )
    mlmodel.short_description = "Real-ESRGAN realesr-animevideov3, 4x anime upscaling (BSD-3-Clause)"
    mlmodel.author = "Xintao Wang et al. (Real-ESRGAN); converted for GIF Widget"
    mlmodel.license = "BSD-3-Clause"
    mlmodel.save(out_path)
    print("saved", out_path)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "Models/AnimeSR.mlpackage")
