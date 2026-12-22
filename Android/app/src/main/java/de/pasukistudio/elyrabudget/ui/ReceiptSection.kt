package de.pasukistudio.elyrabudget.ui

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.pdf.PdfRenderer
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.FileProvider
import androidx.core.graphics.createBitmap
import de.pasukistudio.elyrabudget.AppViewModel
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.ReceiptName
import de.pasukistudio.elyrabudget.sync.ReceiptPath
import java.io.File
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Der Name eines Belegs, wie ihn die Person sieht. */
internal fun receiptTitle(filename: String?): String = ReceiptName.display(filename, Texts.s(R.string.editors_receipt))

/**
 * Der Beleg einer Buchung wie in iOS: mit Beleg Name und Auge (öffnet ihn), „Teilen“ und „Beleg entfernen“, sonst
 * eine Zeile zum Hinzufügen, ohne Pro mit Schloss. Gelesen wird erst in `onPicked`, abseits der Oberfläche.
 */
@Composable
internal fun ReceiptRows(
    vm: AppViewModel, household: String, transaction: String, path: String?, busy: Boolean,
    onPicked: (read: () -> PickedReceipt?) -> Unit, onRemove: () -> Unit,
) {
    val context = LocalContext.current
    val focus = LocalFocusManager.current
    val pro by vm.isPro.collectAsState()
    var menu by remember { mutableStateOf(false) }
    var removing by remember { mutableStateOf(false) }
    var showing by remember { mutableStateOf(false) }
    val files = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri -> uri?.let { onPicked { context.readReceipt(it, named = true) } } }
    val gallery = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri -> uri?.let { onPicked { context.readReceipt(it, named = false) } } }
    var photo by remember { mutableStateOf<File?>(null) }
    val camera = rememberLauncherForActivityResult(ActivityResultContracts.TakePicture()) { taken ->
        val file = photo
        photo = null
        if (file != null) {
            if (taken) onPicked { file.readBytes().also { file.delete() }.takeIf { it.isNotEmpty() }?.let { PickedReceipt(it) } } else file.delete()
        }
    }

    if (busy) {
        val label = stringResource(R.string.editors_receipt_loading)
        ActionLine(label, null, MaterialTheme.colorScheme.onSurfaceVariant, trailing = { CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp) })
        return
    }
    if (path == null) {
        val add = stringResource(R.string.editors_receipt_add)
        val accent = MaterialTheme.colorScheme.primary.readable()
        Box {
            ActionLine(
                add, if (pro) "paperclip" else "lock.fill", accent, trailing = if (pro) null else { { ProBadge() } },
            ) { focus.clearFocus(); if (pro) menu = true else vm.paywallFeature.value = ReceiptTexts.PRO_FEATURE }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                if (hasCamera(context)) MenuAction(stringResource(R.string.editors_camera), "camera") {
                    menu = false
                    val file = File(File(context.cacheDir, "camera").apply { mkdirs() }, "${UUID.randomUUID()}.jpg")
                    photo = file
                    runCatching { camera.launch(FileProvider.getUriForFile(context, context.packageName + ".files", file)) }.onFailure { photo = null }
                }
                MenuAction(stringResource(R.string.editors_gallery), "photo.on.rectangle") {
                    menu = false
                    gallery.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                }
                MenuAction(stringResource(R.string.editors_files), "folder") { menu = false; files.launch(arrayOf("image/*", "application/pdf")) }
            }
        }
        return
    }

    var loading by remember(path) { mutableStateOf(true) }
    var data by remember(path) { mutableStateOf<ByteArray?>(null) }
    LaunchedEffect(path) {
        data = vm.loadReceipt(household, transaction, path)
        loading = false
    }
    val name = receiptTitle(ReceiptPath.filename(path))
    val content = data
    ActionLine(
        if (loading) stringResource(R.string.editors_receipt_loading) else name, "doc.fill", MaterialTheme.colorScheme.onSurface,
        trailing = if (content == null) null else { { Icon(Icons2.of("eye"), null, Modifier.size(22.dp), tint = MaterialTheme.colorScheme.primary) } },
        onClick = if (content == null) null else { { focus.clearFocus(); showing = true } },
    )
    if (!loading && content == null) FormNote(stringResource(R.string.editors_receipt_unavailable))
    if (content != null) {
        ActionLine(stringResource(R.string.sheets_receipt_share), "square.and.arrow.up", MaterialTheme.colorScheme.primary.readable()) {
            runCatching { shareFile(context, name, content, ReceiptPath.contentType(content)) }
        }
    }
    FormDivider()
    ActionLine(ReceiptTexts.REMOVE, null, DesignColor.over.readable()) { removing = true }

    if (showing && content != null) ReceiptPreview(content) { showing = false }
    if (removing) AlertDialog(
        onDismissRequest = { removing = false },
        title = { Text(ReceiptTexts.REMOVE_TITLE) },
        text = { Text(ReceiptTexts.REMOVE_MESSAGE) },
        confirmButton = {
            TextButton(onClick = { removing = false; onRemove() }) { Text(stringResource(R.string.sheets_receipt_remove), color = DesignColor.over.readable()) }
        },
        dismissButton = { TextButton(onClick = { removing = false }) { Text(stringResource(R.string.editors_cancel)) } },
    )
}

/** Eine Zeile einer Karte, die etwas tut. */
@Composable
internal fun ActionLine(title: String, symbol: String?, color: Color, trailing: (@Composable () -> Unit)? = null, onClick: (() -> Unit)? = null) {
    Row(
        Modifier.fillMaxWidth().let { if (onClick != null) it.clickable(role = Role.Button, onClick = onClick) else it }
            .heightIn(min = 52.dp).padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        if (symbol != null) Icon(Icons2.of(symbol), null, Modifier.size(20.dp), tint = color)
        Text(title, Modifier.weight(1f), style = DesignType.body, color = color, maxLines = 2, overflow = TextOverflow.Ellipsis)
        trailing?.invoke()
    }
}

private fun Context.readReceipt(uri: Uri, named: Boolean): PickedReceipt? {
    val data = contentResolver.openInputStream(uri)?.use { it.readBytes() } ?: return null
    val name = if (!named) null else contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
        if (it.moveToFirst()) it.getString(0) else null
    }
    return PickedReceipt(data, name)
}

/** Der Beleg im Ganzen; ein PDF Seite für Seite, ein Foto lässt sich mit zwei Fingern vergrößern. */
@Composable
private fun ReceiptPreview(data: ByteArray, onClose: () -> Unit) {
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        SheetWindow()
        Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
            Column(Modifier.fillMaxSize().statusBarsPadding()) {
                SheetHeader(stringResource(R.string.editors_receipt), onClose, closeTitle = stringResource(R.string.shell_done))
                if (ReceiptPath.contentType(data) == "application/pdf") PdfPages(data) else Photo(data)
            }
        }
    }
}

@Composable
private fun Unreadable() = Box(Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
    Text(stringResource(R.string.sheets_receipt_open_failed), color = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable
private fun Photo(data: ByteArray) {
    val bitmap = remember(data) { runCatching { BitmapFactory.decodeByteArray(data, 0, data.size) }.getOrNull() }
    if (bitmap == null) { Unreadable(); return }
    var scale by remember { mutableFloatStateOf(1f) }
    var shift by remember { mutableStateOf(Offset.Zero) }
    Image(
        bitmap.asImageBitmap(), stringResource(R.string.editors_receipt), contentScale = ContentScale.Fit,
        modifier = Modifier.fillMaxSize().clipToBounds().pointerInput(Unit) {
            detectTransformGestures { _, pan, zoom, _ ->
                scale = (scale * zoom).coerceIn(1f, 6f)
                val reach = Offset(size.width * (scale - 1) / 2, size.height * (scale - 1) / 2)
                shift = Offset((shift.x + pan.x).coerceIn(-reach.x, reach.x), (shift.y + pan.y).coerceIn(-reach.y, reach.y))
            }
        }.graphicsLayer { scaleX = scale; scaleY = scale; translationX = shift.x; translationY = shift.y },
    )
}

/** Hält ein PDF offen; `PdfRenderer` liest nur Dateien und immer nur eine Seite zugleich. */
private class PdfFile(context: Context, data: ByteArray) {
    private val file = File.createTempFile("beleg", ".pdf", context.cacheDir).apply { writeBytes(data) }
    private val renderer = try {
        PdfRenderer(ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY))
    } catch (error: Exception) {
        file.delete()
        throw error
    }
    private var closed = false
    val pages: Int = renderer.pageCount

    @Synchronized
    fun page(index: Int, width: Int): Bitmap? {
        if (closed) return null
        return renderer.openPage(index).use { page ->
            createBitmap(width, (width.toLong() * page.height / page.width).toInt().coerceIn(1, width * 4)).also {
                it.eraseColor(android.graphics.Color.WHITE)
                page.render(it, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
            }
        }
    }

    @Synchronized
    fun close() {
        if (closed) return
        closed = true
        renderer.close()
        file.delete()
    }
}

@Composable
private fun PdfPages(data: ByteArray) {
    val context = LocalContext.current
    // Ein geschütztes oder kaputtes PDF lässt sich nicht öffnen.
    val pdf = remember(data) { runCatching { PdfFile(context, data) }.getOrNull() }
    DisposableEffect(pdf) { onDispose { pdf?.close() } }
    if (pdf == null) { Unreadable(); return }
    val width = context.resources.displayMetrics.widthPixels.coerceAtMost(1600)
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        items((0 until pdf.pages).toList()) { index ->
            val page by produceState<Bitmap?>(null, pdf, index) {
                value = withContext(Dispatchers.IO) { runCatching { pdf.page(index, width) }.getOrNull() }
            }
            val shown = page
            if (shown == null) Box(Modifier.fillMaxWidth().aspectRatio(0.707f), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
            else Image(shown.asImageBitmap(), stringResource(R.string.editors_receipt), Modifier.fillMaxWidth(), contentScale = ContentScale.FillWidth)
        }
    }
}
