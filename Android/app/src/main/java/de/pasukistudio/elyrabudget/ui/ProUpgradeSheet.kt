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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import de.pasukistudio.elyrabudget.AppViewModel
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
                        navigationIcon = { TextButton(onClick = { vm.paywallFeature.value = null }) { Text("Schließen") } },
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
            title = { Text("Käufe wiederherstellen") },
            text = { Text(message) },
            confirmButton = { TextButton(onClick = billing::clearRestoreMessage) { Text("OK") } },
        )
    }

    state.error?.let { message ->
        AlertDialog(
            onDismissRequest = billing::clearError,
            title = { Text("Kauf nicht möglich") },
            text = { Text(message) },
            confirmButton = { TextButton(onClick = billing::clearError) { Text("OK") } },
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
        Text("Mehr Überblick. Mehr Ruhe.", style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
        Text(
            "Enthalten in Elyra Budget Pro: $feature",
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
            Text("Das ist enthalten", style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
            Text("Frei", Modifier.width(44.dp), textAlign = TextAlign.Center, style = MaterialTheme.typography.bodyMedium)
            Text("Pro", Modifier.width(44.dp), textAlign = TextAlign.Center, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Bold)
        }
        Comparison("Buchungen, Budgets, Fixkosten, Sparziele", free = true)
        Comparison("Datensicherung und deine Geräte", free = true)
        Comparison("Einladung in einen Haushalt annehmen", free = true)
        HorizontalDivider()
        Comparison("Haushalt teilen", detail = "Eine Person zahlt, Eingeladene nichts")
        Comparison("Statistiken und Monatsberichte")
        Comparison("Sparprognosen und Hinweise dazu")
        Comparison("CSV-Import, CSV- und PDF-Export")
        Comparison("Belege an Buchungen")
        Comparison("Wiederkehrende Buchungen erkennen")
        Comparison("Eigene Farben")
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
                if (free) "frei enthalten" else "nicht frei",
                tint = if (free) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.size(18.dp),
            )
        }
        Box(Modifier.width(44.dp), contentAlignment = Alignment.Center) {
            Icon(Icons.Filled.Check, "in Pro enthalten", tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(18.dp))
        }
    }
}

@Composable
private fun PlanSelection(state: BillingState, onSelect: (ProPlan) -> Unit) {
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text("Wähle dein Pro-Modell", style = MaterialTheme.typography.titleMedium)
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
                    else -> Text("Nicht verfügbar", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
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
                Text("Pro ist bereits freigeschaltet", color = Color(0xFF34C759))
            }
            else -> when (val offer = state.offerState) {
                ProOfferState.Available -> if (product != null) {
                    Button(onClick = onPurchase, modifier = Modifier.fillMaxWidth()) {
                        Text(if (product.trialDays != null) "${product.trialDays} Tage kostenlos testen" else "Pro kaufen – ${product.price}")
                    }
                }
                ProOfferState.Loading -> Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                    Text("Pro-Angebot wird geladen …", color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                is ProOfferState.Failed -> {
                    Hint(offer.message)
                    OutlinedButton(onClick = onRetry) { Text("Erneut versuchen") }
                }
            }
        }

        TextButton(onClick = onRestore, enabled = !state.isRestoring) {
            if (state.isRestoring) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp) else Text("Käufe wiederherstellen")
        }

        if (product?.trialDays != null) {
            Text(
                "${product.trialDays} Tage kostenlos, danach ${product.price}. Während der Testphase jederzeit kündbar.",
                style = MaterialTheme.typography.bodySmall, textAlign = TextAlign.Center,
            )
        }
        Text(
            "Du kannst Pro später jederzeit in den Abo-Einstellungen von Google Play verwalten.",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center,
        )
        Text(
            if (state.selected == ProPlan.LIFETIME) {
                "Für immer ist ein einmaliger Kauf ohne automatische Verlängerung."
            } else {
                "Das ausgewählte Abo verlängert sich automatisch, sofern es nicht rechtzeitig vor Ablauf gekündigt wird. Verwaltung und Kündigung erfolgen in Google Play unter „Zahlungen und Abos“."
            },
            style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center,
        )
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            TextButton(onClick = { uri.openUri(PRIVACY_URL) }) { Text("Datenschutz") }
            TextButton(onClick = { uri.openUri(TERMS_URL) }) { Text("Nutzungsbedingungen") }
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
