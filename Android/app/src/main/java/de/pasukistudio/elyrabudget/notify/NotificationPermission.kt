package de.pasukistudio.elyrabudget.notify

import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.Budget

/** Ob das System der App Mitteilungen erlaubt, wie `NotificationPermission` in der iOS-App. */
enum class NotificationPermission {
    /** Alles in Ordnung, kein Hinweis. */
    ALLOWED,

    /** Noch nicht gefragt (oder einmal abgelehnt): der Knopf fragt die Berechtigung ab. */
    NOT_ASKED,

    /** Ausgeschaltet oder dauerhaft abgelehnt: nur die Systemeinstellungen helfen. */
    DENIED,
    ;

    /** Der Hinweis über den Schaltern, nichts bei `ALLOWED`. */
    val hint: String?
        get() = when (this) {
            DENIED -> Texts.s(R.string.system_permission_denied)
            NOT_ASKED -> Texts.s(R.string.system_permission_not_asked)
            ALLOWED -> null
        }

    companion object {
        /**
         * Nach dem Speichern eines Budgets mit Limit ist der Moment zu fragen (wie iOS): Seine Warnung braucht die
         * Erlaubnis, und der Schalter ist von Anfang an an.
         */
        fun asksAfterSavingBudget(budgetWarnings: Boolean, limit: java.math.BigDecimal, permission: NotificationPermission): Boolean =
            budgetWarnings && limit.signum() > 0 && permission == NOT_ASKED

        /** Das höchste Limit der Budgets, die neu oder geändert sind; 0, wenn nichts gespeichert wurde. */
        fun savedLimit(before: List<Budget>, after: List<Budget>): java.math.BigDecimal =
            (after.filter { !it.isArchived } - before.toSet()).maxOfOrNull { it.limit } ?: java.math.BigDecimal.ZERO

        const val FIRST_RUNTIME_PERMISSION_SDK = 33

        /**
         * @param notificationsEnabled `areNotificationsEnabled()`
         * @param sdk Android-Version (`Build.VERSION.SDK_INT`)
         * @param permissionGranted `POST_NOTIFICATIONS` erteilt (ab Android 13)
         * @param alreadyAsked die App hat den Dialog schon einmal gezeigt
         * @param canShowRationale `shouldShowRequestPermissionRationale`: nach einer Ablehnung wahr,
         * nach der zweiten (dauerhaft) und vor der ersten Frage falsch
         */
        fun resolve(
            notificationsEnabled: Boolean,
            sdk: Int,
            permissionGranted: Boolean,
            alreadyAsked: Boolean,
            canShowRationale: Boolean,
        ): NotificationPermission {
            if (notificationsEnabled) return ALLOWED
            // Vor Android 13 gibt es keinen Dialog; der Nutzer hat sie in den Einstellungen abgeschaltet.
            if (sdk < FIRST_RUNTIME_PERMISSION_SDK) return DENIED
            // Erteilt, aber im System ausgeschaltet (App oder Kanal).
            if (permissionGranted) return DENIED
            if (!alreadyAsked) return NOT_ASKED
            return if (canShowRationale) NOT_ASKED else DENIED
        }
    }
}
