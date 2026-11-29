package org.whatstickers.studio

import android.app.Application

class WhatStickersApplication : Application() {
    lateinit var bridge: NodeBridge
        private set

    override fun onCreate() {
        super.onCreate()
        cacheDir.resolve("selected-video.mp4").delete()
        cacheDir.resolve("sticker").deleteRecursively()
        bridge = NodeBridge(this)
    }
}
