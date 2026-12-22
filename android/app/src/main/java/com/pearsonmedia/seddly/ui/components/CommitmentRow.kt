package com.pearsonmedia.seddly.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.RadioButtonUnchecked
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SwipeToDismissBox
import androidx.compose.material3.SwipeToDismissBoxValue
import androidx.compose.material3.Text
import androidx.compose.material3.rememberSwipeToDismissBoxState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.data.local.entity.CommitmentCategory
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.local.entity.CommitmentStatus
import com.pearsonmedia.seddly.ui.label
import com.pearsonmedia.seddly.ui.theme.SeddlyTheme

/** One promise as the ledger shows it: who, what, when and how it stands. */
@Composable
fun CommitmentRowContent(commitment: CommitmentEntity, modifier: Modifier = Modifier, showName: Boolean = true) {
    val status = CommitmentStatus.fromValue(commitment.status)
    Row(modifier.fillMaxWidth().height(IntrinsicSize.Min).padding(vertical = 16.dp)) {
        Box(Modifier.width(3.dp).fillMaxHeight().background(statusTone(status).text, CircleShape))
        Column(Modifier.padding(start = 14.dp).weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Row(verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(
                    if (showName) commitment.entityName else commitment.summary,
                    style = MaterialTheme.typography.titleMedium,
                    maxLines = if (showName) 2 else 3, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f)
                )
                StatusTag(status)
            }
            if (showName) {
                Text(commitment.summary, style = MaterialTheme.typography.bodyMedium, maxLines = 3, overflow = TextOverflow.Ellipsis)
            }
            FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                val isLate = commitment.isOverdue
                Text(
                    whenLabel(commitment),
                    style = MaterialTheme.typography.bodySmall,
                    fontWeight = if (isLate) FontWeight.SemiBold else null,
                    color = if (isLate) SeddlyTheme.colors.late.text else SeddlyTheme.colors.muted,
                    modifier = Modifier.padding(end = 12.dp)
                )
                val category = CommitmentCategory.fromValue(commitment.category)
                val detail = commitment.dollarAmount?.let(::formatMoney)
                    ?: category.takeIf { it != CommitmentCategory.UNCATEGORIZED }?.let { stringResource(it.label) }
                if (detail != null) {
                    Text(
                        detail, style = MaterialTheme.typography.bodySmall,
                        fontWeight = if (commitment.dollarAmount != null) FontWeight.SemiBold else null,
                        color = if (commitment.dollarAmount != null) MaterialTheme.colorScheme.onSurface else SeddlyTheme.colors.muted
                    )
                }
            }
        }
    }
}

/**
 * A ledger row. Swiping has the same effect as the actions TalkBack and
 * Switch Access offer, and everything it does can be undone.
 */
@Composable
fun CommitmentRow(
    commitment: CommitmentEntity,
    isSelected: Boolean,
    isSelectionMode: Boolean,
    onClick: () -> Unit,
    onSelect: () -> Unit,
    onFulfil: () -> Unit,
    onDismiss: () -> Unit,
    onSnooze: () -> Unit,
    modifier: Modifier = Modifier
) {
    val status = CommitmentStatus.fromValue(commitment.status)
    val isFinished = status == CommitmentStatus.FULFILLED || status == CommitmentStatus.DISMISSED
    val canSwipe = !isSelectionMode && !isFinished
    val swipe = rememberSwipeToDismissBoxState()
    LaunchedEffect(swipe.currentValue) {
        when (swipe.currentValue) {
            SwipeToDismissBoxValue.StartToEnd -> onFulfil()
            SwipeToDismissBoxValue.EndToStart -> onDismiss()
            SwipeToDismissBoxValue.Settled -> return@LaunchedEffect
        }
        swipe.snapTo(SwipeToDismissBoxValue.Settled)
    }

    val fulfil = stringResource(R.string.mark_fulfilled)
    val dismiss = stringResource(R.string.dismiss)
    val snooze = stringResource(R.string.snooze_three_days)
    val select = stringResource(R.string.select)
    val actions = buildList {
        fun add(label: String, action: () -> Unit) = add(CustomAccessibilityAction(label) { action(); true })
        if (canSwipe) {
            add(fulfil, onFulfil)
            add(dismiss, onDismiss)
            if (!commitment.isSnoozed() && status != CommitmentStatus.DISPUTED) add(snooze, onSnooze)
        }
        if (!isSelectionMode) add(select, onSelect)
    }

    SwipeToDismissBox(
        state = swipe,
        backgroundContent = { SwipeBackground(swipe.dismissDirection, fulfil, dismiss) },
        enableDismissFromStartToEnd = canSwipe,
        enableDismissFromEndToStart = canSwipe,
        modifier = modifier
    ) {
        Column(
            Modifier
                .background(if (isSelected) SeddlyTheme.colors.accentWash else SeddlyTheme.colors.paper)
                .combinedClickable(
                    onClickLabel = if (isSelectionMode) null else stringResource(R.string.open),
                    onLongClickLabel = select,
                    onLongClick = onSelect,
                    onClick = onClick
                )
                .semantics {
                    customActions = actions
                    if (isSelectionMode || isSelected) selected = isSelected
                }
                .padding(horizontal = 20.dp)
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (isSelectionMode) {
                    Icon(
                        if (isSelected) Icons.Default.CheckCircle else Icons.Default.RadioButtonUnchecked,
                        contentDescription = null,
                        tint = if (isSelected) SeddlyTheme.colors.accentText else SeddlyTheme.colors.ruleStrong,
                        modifier = Modifier.padding(end = 14.dp).size(24.dp)
                    )
                }
                CommitmentRowContent(commitment)
            }
            Rule()
        }
    }
}

@Composable
private fun SwipeBackground(direction: SwipeToDismissBoxValue, fulfil: String, dismiss: String) {
    val isFulfil = direction == SwipeToDismissBoxValue.StartToEnd
    if (direction == SwipeToDismissBoxValue.Settled) return
    val tone = statusTone(if (isFulfil) CommitmentStatus.FULFILLED else CommitmentStatus.DISMISSED)
    Box(
        Modifier.fillMaxSize().background(tone.wash).padding(horizontal = 24.dp),
        contentAlignment = if (isFulfil) Alignment.CenterStart else Alignment.CenterEnd
    ) {
        Text(if (isFulfil) fulfil else dismiss, color = tone.text, style = MaterialTheme.typography.labelLarge)
    }
}
