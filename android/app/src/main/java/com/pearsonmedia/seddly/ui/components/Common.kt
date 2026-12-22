package com.pearsonmedia.seddly.ui.components

import androidx.annotation.StringRes
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.data.local.entity.CommitmentStatus
import com.pearsonmedia.seddly.ui.label
import com.pearsonmedia.seddly.ui.theme.SeddlyTheme
import com.pearsonmedia.seddly.ui.theme.Tone

/** Lines stop being comfortable to read beyond this, so tablets centre the content. */
val READING_WIDTH = 640.dp

/** The frame of every screen. Its padding keeps content clear of the system bars, the cutout and the keyboard. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SeddlyScreen(
    title: String,
    onBack: (() -> Unit)?,
    modifier: Modifier = Modifier,
    isClose: Boolean = false,
    actions: @Composable RowScope.() -> Unit = {},
    content: @Composable (PaddingValues) -> Unit
) {
    Scaffold(
        modifier = modifier,
        contentWindowInsets = WindowInsets.safeDrawing,
        topBar = {
            TopAppBar(
                title = { Text(title, style = MaterialTheme.typography.titleLarge, modifier = Modifier.semantics { heading() }) },
                navigationIcon = {
                    if (onBack != null) {
                        IconButton(onClick = onBack) {
                            if (isClose) Icon(Icons.Default.Close, stringResource(R.string.close))
                            else Icon(Icons.AutoMirrored.Filled.ArrowBack, stringResource(R.string.back))
                        }
                    }
                },
                actions = actions,
                colors = TopAppBarDefaults.topAppBarColors(
                    containerColor = SeddlyTheme.colors.paper, scrolledContainerColor = SeddlyTheme.colors.paper
                )
            )
        },
        content = content
    )
}

/** A scrolling page, centred on wide screens. */
@Composable
fun Page(
    padding: PaddingValues,
    modifier: Modifier = Modifier,
    spacing: Arrangement.Vertical = Arrangement.spacedBy(16.dp),
    content: @Composable ColumnScope.() -> Unit
) {
    Box(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(padding), contentAlignment = Alignment.TopCenter) {
        Column(
            modifier.widthIn(max = READING_WIDTH).fillMaxWidth().padding(start = 20.dp, end = 20.dp, top = 8.dp, bottom = 32.dp),
            verticalArrangement = spacing, content = content
        )
    }
}

@Composable
fun PrimaryButton(text: String, onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true, icon: ImageVector? = null) {
    Button(
        onClick = onClick,
        enabled = enabled,
        colors = ButtonDefaults.buttonColors(containerColor = SeddlyTheme.colors.accent, contentColor = Color.White),
        shape = MaterialTheme.shapes.medium,
        modifier = modifier.heightIn(min = 48.dp)
    ) { ButtonLabel(text, icon) }
}

@Composable
fun SecondaryButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    icon: ImageVector? = null,
    color: Color = MaterialTheme.colorScheme.onSurface
) {
    OutlinedButton(
        onClick = onClick,
        enabled = enabled,
        colors = ButtonDefaults.outlinedButtonColors(contentColor = color),
        border = BorderStroke(1.dp, SeddlyTheme.colors.ruleStrong.copy(alpha = if (enabled) 0.7f else 0.3f)),
        shape = MaterialTheme.shapes.medium,
        modifier = modifier.heightIn(min = 48.dp)
    ) { ButtonLabel(text, icon) }
}

@Composable
private fun ButtonLabel(text: String, icon: ImageVector?) {
    if (icon != null) Icon(icon, contentDescription = null, Modifier.padding(end = 8.dp).size(18.dp))
    Text(text, textAlign = TextAlign.Center)
}

@Composable
fun statusTone(status: CommitmentStatus): Tone = when (status) {
    CommitmentStatus.PENDING -> SeddlyTheme.colors.due
    CommitmentStatus.FULFILLED -> SeddlyTheme.colors.kept
    CommitmentStatus.OVERDUE -> SeddlyTheme.colors.late
    CommitmentStatus.DISPUTED -> Tone(SeddlyTheme.colors.accentText, SeddlyTheme.colors.accentWash)
    CommitmentStatus.DISMISSED -> Tone(SeddlyTheme.colors.muted, SeddlyTheme.colors.sunken)
}

@Composable
fun StatusTag(status: CommitmentStatus, modifier: Modifier = Modifier) {
    val tone = statusTone(status)
    Text(
        stringResource(status.label),
        style = MaterialTheme.typography.labelMedium,
        color = tone.text,
        modifier = modifier.background(tone.wash, MaterialTheme.shapes.extraSmall).padding(horizontal = 8.dp, vertical = 3.dp)
    )
}

@Composable
fun SectionTitle(@StringRes text: Int, modifier: Modifier = Modifier) {
    Text(
        stringResource(text),
        style = MaterialTheme.typography.titleSmall,
        color = SeddlyTheme.colors.muted,
        modifier = modifier.semantics { heading() }
    )
}

@Composable
fun Rule(modifier: Modifier = Modifier) = HorizontalDivider(modifier, color = SeddlyTheme.colors.rule)

/** A quiet bordered box. */
@Composable
fun Panel(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    Surface(
        color = SeddlyTheme.colors.surface,
        shape = MaterialTheme.shapes.large,
        border = BorderStroke(1.dp, SeddlyTheme.colors.rule),
        modifier = modifier.fillMaxWidth()
    ) { Column(content = content) }
}

/** Something that went wrong or needs attention. Read out by TalkBack when it appears. */
@Composable
fun Notice(text: String, modifier: Modifier = Modifier, isError: Boolean = false, action: String? = null, onAction: () -> Unit = {}) {
    val tone = if (isError) SeddlyTheme.colors.late else Tone(MaterialTheme.colorScheme.onSurface, SeddlyTheme.colors.accentWash)
    Column(
        modifier.fillMaxWidth().background(tone.wash, MaterialTheme.shapes.medium).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Text(
            text, color = tone.text, style = MaterialTheme.typography.bodyMedium,
            modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite }
        )
        if (action != null) SecondaryButton(action, onAction)
    }
}

@Composable
fun Loading(modifier: Modifier = Modifier) {
    val label = stringResource(R.string.loading)
    Box(modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        CircularProgressIndicator(Modifier.semantics { contentDescription = label })
    }
}

/** Fills the space of a list that has nothing in it. Scrolls, because large text may not fit. */
@Composable
fun EmptyState(title: String, text: String?, modifier: Modifier = Modifier, actions: @Composable ColumnScope.() -> Unit = {}) {
    Box(modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Column(
            Modifier.verticalScroll(rememberScrollState()).widthIn(max = 420.dp).padding(32.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            Text(title, style = MaterialTheme.typography.titleLarge, textAlign = TextAlign.Center, modifier = Modifier.semantics { heading() })
            if (text != null) {
                Text(text, style = MaterialTheme.typography.bodyMedium, color = SeddlyTheme.colors.muted, textAlign = TextAlign.Center)
            }
            actions()
        }
    }
}

@Composable
fun LabelledRow(label: String, value: String, modifier: Modifier = Modifier) {
    val style = MaterialTheme.typography.bodyMedium
    val frame = modifier.fillMaxWidth().semantics(mergeDescendants = true) {}.padding(vertical = 12.dp)
    // Two columns would break the labels in the middle of a word.
    if (LocalDensity.current.fontScale > 1.4f) {
        Column(frame) {
            Text(label, style = style, color = SeddlyTheme.colors.muted)
            Text(value, style = style)
        }
    } else {
        Row(frame, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            Text(label, style = style, color = SeddlyTheme.colors.muted, modifier = Modifier.weight(0.4f))
            Text(value, style = style, modifier = Modifier.weight(0.6f))
        }
    }
}

/** Shown on a screen that a link or a lapsed subscription leads to without the plan it needs. */
@Composable
fun PlanRequired(@StringRes feature: Int, onSeePlans: () -> Unit, modifier: Modifier = Modifier) =
    EmptyState(stringResource(feature), stringResource(R.string.pro_plus_required), modifier) {
        PrimaryButton(stringResource(R.string.see_plans), onSeePlans, Modifier.padding(top = 12.dp))
    }

/** A row that opens something or explains something. */
@Composable
fun PanelRow(
    title: String,
    text: String? = null,
    onClick: (() -> Unit)? = null,
    enabled: Boolean = true,
    /** Set for a row that does something right here. Without it, an arrow says that it leads elsewhere. */
    actionColor: Color? = null
) {
    Row(
        Modifier.fillMaxWidth()
            .then(if (onClick != null) Modifier.clickable(enabled = enabled, role = Role.Button, onClick = onClick) else Modifier.semantics(mergeDescendants = true) {})
            .heightIn(min = 52.dp).padding(horizontal = 16.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                title, style = MaterialTheme.typography.bodyLarge,
                color = if (enabled) actionColor ?: MaterialTheme.colorScheme.onSurface else SeddlyTheme.colors.muted
            )
            if (text != null) Text(text, style = MaterialTheme.typography.bodyMedium, color = SeddlyTheme.colors.muted)
        }
        if (onClick != null && actionColor == null) {
            Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null, tint = SeddlyTheme.colors.muted)
        }
    }
}

@Composable
fun PanelSwitchRow(title: String, text: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(
        Modifier.fillMaxWidth().toggleable(value = checked, role = Role.Switch, onValueChange = onChange)
            .padding(horizontal = 16.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp)
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, style = MaterialTheme.typography.bodyLarge)
            Text(text, style = MaterialTheme.typography.bodyMedium, color = SeddlyTheme.colors.muted)
        }
        // The whole row toggles, so the switch itself takes no input.
        Switch(checked = checked, onCheckedChange = null)
    }
}
