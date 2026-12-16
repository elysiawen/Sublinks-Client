package com.follow.clash.common

import android.content.ComponentName

object Components {
    // The components below keep the Kotlin package they are declared in.
    const val PACKAGE_NAME = "com.sublinks.flclash"

    private const val CLASS_PACKAGE = "com.follow.clash"

    val mainActivity =
        ComponentName(GlobalState.packageName, "${CLASS_PACKAGE}.MainActivity")

    val quickActionActivity =
        ComponentName(GlobalState.packageName, "${CLASS_PACKAGE}.QuickActionActivity")

    val serviceBroadcastReceiver =
        ComponentName(GlobalState.packageName, "${CLASS_PACKAGE}.ServiceBroadcastReceiver")

    val bootRestoreReceiver =
        ComponentName(GlobalState.packageName, "${CLASS_PACKAGE}.BootRestoreReceiver")
}
