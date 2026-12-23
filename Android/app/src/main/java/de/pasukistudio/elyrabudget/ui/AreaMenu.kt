package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.data.Household

/** Der gewählte Bereich oben links; das Menü wechselt ihn, wie `BudgetGroupMenu` auf iOS. */
@Composable
fun AreaMenu(
    areas: List<Household>,
    selected: Household?,
    onSelect: (Household) -> Unit,
    onEdit: (Household) -> Unit,
    onAdd: () -> Unit,
    onManage: () -> Unit,
) {
    var open by remember { mutableStateOf(false) }
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    val spoken = if (selected == null) stringResource(R.string.shell_select_area)
    else stringResource(R.string.shell_area_spoken, selected.name, selected.currency)
    Box {
        Surface(
            onClick = { open = true }, shape = CircleShape, color = MaterialTheme.colorScheme.surfaceContainer, shadowElevation = 2.dp,
            modifier = Modifier.clearAndSetSemantics {
                contentDescription = spoken
                role = Role.DropdownList
                onClick { open = true; true }
            },
        ) {
            Row(
                Modifier.heightIn(min = 44.dp).padding(horizontal = 12.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                Icon(Icons2.of(selected?.iconName ?: "person.2.fill"), null, Modifier.size(22.dp), tint = selected?.let { itemColor(it.colorHex) } ?: grey)
                // Bei sehr großer Schrift bliebe neben dem Namen kein Platz für die Knöpfe.
                if (!isLargeType()) Text(
                    selected?.name ?: stringResource(R.string.shell_select_area), Modifier.widthIn(max = if (selected != null) 96.dp else 160.dp),
                    style = DesignType.subheadline.copy(fontWeight = FontWeight.SemiBold), maxLines = 1, overflow = TextOverflow.Ellipsis,
                )
                Icon(Icons2.of("chevron.down"), null, Modifier.size(16.dp), tint = grey)
            }
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            for (area in areas) {
                val current = area.id == selected?.id
                DropdownMenuItem(
                    text = { Text("${area.name} · ${area.currency}") },
                    leadingIcon = { Icon(Icons2.of(area.iconName), null, tint = itemColor(area.colorHex)) },
                    trailingIcon = if (current) { { Icon(Icons2.of("checkmark"), null, Modifier.size(20.dp)) } } else null,
                    modifier = Modifier.semantics { this.selected = current },
                    onClick = { open = false; onSelect(area) },
                )
            }
            if (areas.isNotEmpty()) HorizontalDivider()
            if (selected != null) MenuAction(stringResource(R.string.shell_edit_area, selected.name), "pencil") { open = false; onEdit(selected) }
            MenuAction(stringResource(R.string.shell_add_area), "plus") { open = false; onAdd() }
            MenuAction(stringResource(R.string.shell_manage_areas), "slider.horizontal.3") { open = false; onManage() }
        }
    }
}

/** Ein Eintrag eines Menüs: Symbol und Text. */
@Composable
fun MenuAction(title: String, symbol: String, onClick: () -> Unit) =
    DropdownMenuItem(text = { Text(title) }, leadingIcon = { Icon(Icons2.of(symbol), null) }, onClick = onClick)
