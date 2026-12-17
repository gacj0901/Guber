"""Experimental one-class YOLOX-Nano configuration for local IDC data."""
import os

import torch.nn as nn

from yolox.exp import Exp as BaseExp


class Exp(BaseExp):
    def __init__(self):
        super().__init__()
        self.exp_name = "idc_credential_nano_local"
        self.depth = 0.33
        self.width = 0.25
        self.data_dir = os.environ["IDC_YOLOX_DATA"]
        self.train_ann = "instances_train2017.json"
        self.val_ann = "instances_val2017.json"
        self.num_classes = 1
        self.max_epoch = 15
        self.warmup_epochs = 1
        self.no_aug_epochs = 3
        self.eval_interval = 1
        self.data_num_workers = 0
        self.batch_size = 4
        self.input_size = (416, 416)
        self.test_size = (416, 416)
        self.mosaic_scale = (0.65, 1.35)
        self.random_size = (10, 14)
        self.degrees = 8.0
        self.translate = 0.1
        self.scale = (0.75, 1.25)
        self.shear = 1.5
        self.enable_mixup = False

    def get_model(self, sublinear=False):
        def init_yolo(module):
            for layer in module.modules():
                if isinstance(layer, nn.BatchNorm2d):
                    layer.eps = 1e-3
                    layer.momentum = 0.03

        if "model" not in self.__dict__:
            from yolox.models import YOLOX, YOLOPAFPN, YOLOXHead
            channels = [256, 512, 1024]
            backbone = YOLOPAFPN(self.depth, self.width, in_channels=channels, depthwise=True)
            head = YOLOXHead(self.num_classes, self.width, in_channels=channels, depthwise=True)
            self.model = YOLOX(backbone, head)
        self.model.apply(init_yolo)
        self.model.head.initialize_biases(1e-2)
        return self.model
