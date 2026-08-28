TARGET := iphone:clang:latest:14.0
ARCHS := arm64 arm64e

include $(THEOS)/makefiles/common.mk

TWEAK_NAME := KiraTweakHub

KiraTweakHub_FILES := src/KiraTweakHub.m
KiraTweakHub_CFLAGS := -fobjc-arc
KiraTweakHub_FRAMEWORKS := UIKit Foundation
KiraTweakHub_INSTALL_PATH := /Library/MobileSubstrate/DynamicLibraries

include $(THEOS_MAKE_PATH)/tweak.mk
