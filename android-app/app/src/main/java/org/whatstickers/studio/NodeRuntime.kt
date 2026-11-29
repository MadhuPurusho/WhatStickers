package org.whatstickers.studio

internal object NodeRuntime {
    init {
        System.loadLibrary("node")
        System.loadLibrary("whatstickers-node")
    }

    external fun startNode(arguments: Array<String>): Int
}
