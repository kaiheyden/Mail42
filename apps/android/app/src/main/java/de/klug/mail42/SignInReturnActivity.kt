package de.klug.mail42

import android.app.Activity
import android.content.Intent
import android.os.Bundle

/** Der Browser ruft nach der Anmeldung mail42://anmeldung auf: holt die laufende App nach vorn. */
class SignInReturnActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        startActivity(
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or Intent.FLAG_ACTIVITY_NEW_TASK)
        )
        finish()
    }
}
