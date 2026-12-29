package org.zelo

import android.app.admin.DeviceAdminReceiver

/**
 * Empty Device Admin receiver used only to verify ownership on disposable
 * emulator images. It deliberately declares no admin policies and applies none.
 */
class Z003ProofAdminReceiver : DeviceAdminReceiver()
