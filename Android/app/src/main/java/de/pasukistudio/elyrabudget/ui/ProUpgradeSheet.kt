package de.pasukistudio.elyrabudget.ui

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.RadioButtonUnchecked
import androidx.compose.material.icons.filled.Remove
import androidx.compose.material.icons.filled.Verified
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import de.pasukistudio.elyrabudget.AppViewModel
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.pro.BillingState
import de.pasukistudio.elyrabudget.pro.ProOfferState
import de.pasukistudio.elyrabudget.pro.ProPlan
import kotlinx.coroutines.launch
import androidx.compose.runtime.rememberCoroutineScope

private const val PRIVACY_URL = "https://pasukistudio.de/datenschutz/"
private const val TERMS_URL = "https://play.google.com/about/play-terms/"

private fun Context.findActivity(): Activity? {
    var current: Context? = this
    while (current is ContextWrapper) {
        if (current is Activity) return current
        current = current.baseContext
    }
    return null
}

/**
 * Das Fenster zum Kaufen von Pro (`ProUpgradeView`). Es erscheint, sobald
 * `vm.paywallFeature` einen Funktionsnamen trägt, und schließt, indem es ihn löscht.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ProUpgradeSheet(vm: AppViewModel) {
    val feature by vm.paywallFeature.collectAsState()
    val name = feature ?: return
    val billing = vm.billing
    val state by billing.state.collectAsState()
    val hasPro by vm.isPro.collectAsState()
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    LaunchedEffect(Unit) { billing.loadProducts() }

    Dialog(
        onDismissRequest = { vm.paywallFeature.value = null },
        properties = DialogProperties(usePlatformDefaultWidth = false),
    ) {
        Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
            Scaffold(
                containerColor = MaterialTheme.colorScheme.background,
                topBar = {
                    TopAppBar(
                        title = { Text("Elyra Budget Pro") },
                        navigationIcon = { TextButton(onClick = { vm.paywallFeature.value = null }) { Text(stringResource(R.string.pro_close)) } },
                    )
                },
            ) { padding ->
                Column(
                    Modifier.padding(padding).fillMaxSize().verticalScroll(rememberScrollState()).padding(24.dp),
                    verticalArrangement = Arrangement.spacedBy(24.dp),
                ) {
                    Hero(name)
                    Benefits()
                    PlanSelection(state, billing::select)
                    PurchaseAction(
                        state = state,
                        onRetry = { scope.launch { billing.loadProducts() } },
                        hasPro = hasPro,
                        onPurchase = { context.findActivity()?.let { billing.purchase(it) } },
                        onRestore = { scope.launch { billing.restorePurchases() } },
                    )
                }
            }
        }
    }

    state.restoreMessage?.let { message ->
        AlertDialog(
            onDismissRequest = billing::clearRestoreMessage,
            title = { Text(stringResource(R.string.pro_restore_title)) },
            text = { Text(message) },
            confirmButton = { TextButton(onClick = billing::clearRestoreMessage) { Text(stringResource(R.string.account_ok)) } },
        )
    }

    state.error?.let { message ->
        AlertDialog(
            onDismissRequest = billing::clearError,
            title = { Text(stringResource(R.string.pro_purchase_failed_title)) },
            text = { Text(message) },
            confirmButton = { TextButton(onClick = billing::clearError) { Text(stringResource(R.string.account_ok)) } },
        )
    }
}

@Composable
private fun Hero(feature: String) {
    val accent = MaterialTheme.colorScheme.primary
    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Box(
            Modifier.size(96.dp).clip(RoundedCornerShape(28.dp))
                .background(Brush.linearGradient(listOf(accent, accent.copy(alpha = 0.7f)))),
            contentAlignment = Alignment.Center,
        ) {
            Icon(Icons.Filled.AutoAwesome, null, tint = Color.White, modifier = Modifier.size(42.dp))
        }
        Text(stringResource(R.string.pro_hero_title), style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
        Text(
            stringResource(R.string.pro_hero_feature, feature),
            color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center,
        )
    }
}

@Composable
private fun Benefits() {
    Column(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(MaterialTheme.colorScheme.surfaceContainer).padding(18.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.pro_whats_included), style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
            Text(stringResource(R.string.pro_column_free), Modifier.width(44.dp), textAlign = TextAlign.Center, style = MaterialTheme.typography.bodyMedium)
            Text(stringResource(R.string.pro_column_pro), Modifier.width(44.dp), textAlign = TextAlign.Center, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Bold)
        }
        Comparison(stringResource(R.string.pro_benefit_basics), free = true)
        Comparison(stringResource(R.string.pro_benefit_backup), free = true)
        Comparison(stringResource(R.string.pro_benefit_accept_invitation), free = true)
        HorizontalDivider()
        Comparison(stringResource(R.string.pro_benefit_share), detail = stringResource(R.string.pro_benefit_share_detail))
        Comparison(stringResource(R.string.pro_benefit_statistics))
        Comparison(stringResource(R.string.pro_benefit_forecasts))
        Comparison(stringResource(R.string.pro_benefit_csv))
        Comparison(stringResource(R.string.pro_benefit_receipts))
        Comparison(stringResource(R.string.pro_benefit_recurring))
        Comparison(stringResource(R.string.pro_benefit_colors))
    }
}

@Composable
private fun Comparison(title: String, detail: String? = null, free: Boolean = false) {
    Row(verticalAlignment = Alignment.Top) {
        Column(Modifier.weight(1f).padding(end = 8.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, style = MaterialTheme.typography.bodyMedium)
            if (detail != null) {
                Text(detail, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        Box(Modifier.width(44.dp), contentAlignment = Alignment.Center) {
            Icon(
                if (free) Icons.Filled.Check else Icons.Filled.Remove,
                if (free) stringResource(R.string.pro_included_free) else stringResource(R.string.pro_not_free),
                tint = if (free) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.size(18.dp),
            )
        }
        Box(Modifier.width(44.dp), contentAlignment = Alignment.Center) {
            Icon(Icons.Filled.Check, stringResource(R.string.pro_included_pro), tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(18.dp))
        }
    }
}

@Composable
private fun PlanSelection(state: BillingState, onSelect: (ProPlan) -> Unit) {
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(stringResource(R.string.pro_choose_plan), style = MaterialTheme.typography.titleMedium)
        for (plan in ProPlan.entries) {
            val selected = state.selected == plan
            val shape = RoundedCornerShape(14.dp)
            Row(
                Modifier.fillMaxWidth().clip(shape)
                    .background(if (selected) MaterialTheme.colorScheme.primary.copy(alpha = 0.12f) else MaterialTheme.colorScheme.onSurface.copy(alpha = 0.08f))
                    .clickable { onSelect(plan) }.padding(12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Icon(
                    if (selected) Icons.Filled.CheckCircle else Icons.Filled.RadioButtonUnchecked, null,
                    tint = if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(plan.title, style = MaterialTheme.typography.titleMedium)
                    Text(plan.subtitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                val product = state.products[plan]
                when {
                    product != null -> Text(product.price, style = MaterialTheme.typography.titleMedium)
                    state.isLoading -> CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                    else -> Text(stringResource(R.string.pro_unavailable), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
    }
}

@Composable
private fun PurchaseAction(state: BillingState, onRetry: () -> Unit, hasPro: Boolean, onPurchase: () -> Unit, onRestore: () -> Unit) {
    val uri = LocalUriHandler.current
    val product = state.selectedProduct
    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
        when {
            hasPro -> Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Filled.Verified, null, tint = Color(0xFF34C759))
                Text(stringResource(R.string.pro_already_unlocked), color = Color(0xFF34C759))
            }
            else -> when (val offer = state.offerState) {
                ProOfferState.Available -> if (product != null) {
                    Button(onClick = onPurchase, modifier = Modifier.fillMaxWidth()) {
                        Text(if (product.trialDays != null) pluralStringResource(R.plurals.pro_trial_button, product.trialDays, product.trialDays) else stringResource(R.string.pro_buy, product.price))
                    }
                }
                ProOfferState.Loading -> Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                    Text(stringResource(R.string.pro_loading_offer), color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                is ProOfferState.Failed -> {
                    Hint(offer.message)
                    OutlinedButton(onClick = onRetry) { Text(stringResource(R.string.pro_try_again)) }
                }
            }
        }

        TextButton(onClick = onRestore, enabled = !state.isRestoring) {
            if (state.isRestoring) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp) else Text(stringResource(R.string.pro_restore_purchases))
        }

        if (product?.trialDays != null) {
            Text(
                pluralStringResource(R.plurals.pro_trial_note, product.trialDays, product.trialDays, product.price),
                style = MaterialTheme.typography.bodySmall, textAlign = TextAlign.Center,
            )
        }
        Text(
            stringResource(R.string.pro_manage_later),
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center,
        )
        Text(
            if (state.selected == ProPlan.LIFETIME) {
                stringResource(R.string.pro_lifetime_note)
            } else {
                stringResource(R.string.pro_subscription_note)
            },
            style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center,
        )
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            TextButton(onClick = { uri.openUri(PRIVACY_URL) }) { Text(stringResource(R.string.account_privacy)) }
            TextButton(onClick = { uri.openUri(TERMS_URL) }) { Text(stringResource(R.string.account_terms)) }
        }
        Spacer(Modifier.size(8.dp))
    }
}

@Composable
private fun Hint(text: String) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(Icons.Filled.Info, null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(18.dp))
        Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
    }
}
