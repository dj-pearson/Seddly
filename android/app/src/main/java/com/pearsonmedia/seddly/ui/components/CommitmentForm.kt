package com.pearsonmedia.seddly.ui.components

import android.os.Parcelable
import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CalendarToday
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExposedDropdownMenuAnchorType
import androidx.compose.material3.ExposedDropdownMenuBox
import androidx.compose.material3.ExposedDropdownMenuDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SelectableDates
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.data.local.entity.CommitmentCategory
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.domain.DeadlineRules
import com.pearsonmedia.seddly.domain.MoneyParser
import com.pearsonmedia.seddly.ui.label
import kotlinx.parcelize.Parcelize
import java.math.BigDecimal
import java.math.RoundingMode

/** What the user is typing. Shared by manual entry, screenshot review and editing. */
@Parcelize
data class CommitmentFormState(
    val entityName: String = "",
    val summary: String = "",
    val category: CommitmentCategory = CommitmentCategory.UNCATEGORIZED,
    /** Local noon of the day, as [DeadlineRules.toMillis] stores it. */
    val deadline: Long? = null,
    /** Raw text, so nothing the user typed is changed or dropped. */
    val amount: String = "",
    val notes: String = ""
) : Parcelable {
    val isAmountValid: Boolean get() = amount.isBlank() || MoneyParser.parse(amount) != null
    val isValid: Boolean get() = entityName.isNotBlank() && summary.isNotBlank() && isAmountValid

    /** Null when empty. Check [isAmountValid] first: null must never hide a typing error. */
    val dollarAmount: Double? get() = if (amount.isBlank()) null else MoneyParser.parse(amount)?.toDouble()

    /**
     * Writes what was changed since [original] into a commitment. Everything
     * else stays, because a sync may have updated it while the form was open.
     */
    fun applyTo(commitment: CommitmentEntity, original: CommitmentFormState): CommitmentEntity = commitment.copy(
        entityName = if (entityName == original.entityName) commitment.entityName else entityName.trim(),
        summary = if (summary == original.summary) commitment.summary else summary.trim(),
        category = if (category == original.category) commitment.category else category.value,
        deadline = if (deadline == original.deadline) commitment.deadline else deadline,
        dollarAmount = if (amount == original.amount) commitment.dollarAmount else dollarAmount,
        notes = if (notes == original.notes) commitment.notes else notes.trim().ifEmpty { null }
    )

    companion object {
        fun from(commitment: CommitmentEntity) = CommitmentFormState(
            entityName = commitment.entityName,
            summary = commitment.summary,
            category = CommitmentCategory.fromValue(commitment.category),
            deadline = commitment.deadline,
            amount = commitment.dollarAmount?.let { BigDecimal.valueOf(it).setScale(2, RoundingMode.HALF_UP).toPlainString() }.orEmpty(),
            notes = commitment.notes.orEmpty()
        )

        const val MAX_ENTITY = 100
        const val MAX_SUMMARY = 500
        const val MAX_NOTES = 5_000
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CommitmentForm(
    state: CommitmentFormState,
    onChange: (CommitmentFormState) -> Unit,
    modifier: Modifier = Modifier,
    /** Marks empty required fields, after a first attempt to save. */
    showMissing: Boolean = false
) {
    var showDatePicker by rememberSaveable { mutableStateOf(false) }

    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        val entityMissing = showMissing && state.entityName.isBlank()
        OutlinedTextField(
            value = state.entityName,
            onValueChange = { onChange(state.copy(entityName = it.take(CommitmentFormState.MAX_ENTITY))) },
            label = { Text(stringResource(R.string.form_entity)) },
            placeholder = { Text(stringResource(R.string.form_entity_hint)) },
            isError = entityMissing,
            supportingText = if (entityMissing) ({ Text(stringResource(R.string.form_required)) }) else null,
            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words),
            singleLine = true,
            modifier = Modifier.fillMaxWidth()
        )
        val summaryMissing = showMissing && state.summary.isBlank()
        OutlinedTextField(
            value = state.summary,
            onValueChange = { onChange(state.copy(summary = it.take(CommitmentFormState.MAX_SUMMARY))) },
            label = { Text(stringResource(R.string.form_summary)) },
            isError = summaryMissing,
            supportingText = if (summaryMissing) ({ Text(stringResource(R.string.form_required)) }) else null,
            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
            minLines = 2,
            modifier = Modifier.fillMaxWidth()
        )
        DeadlineField(
            deadline = state.deadline,
            onPick = { showDatePicker = true },
            onClear = { onChange(state.copy(deadline = null)) }
        )
        OutlinedTextField(
            value = state.amount,
            onValueChange = { onChange(state.copy(amount = it.take(20))) },
            label = { Text(stringResource(R.string.form_amount)) },
            isError = !state.isAmountValid,
            supportingText = if (!state.isAmountValid) ({ Text(stringResource(R.string.form_amount_invalid)) }) else null,
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal),
            singleLine = true,
            modifier = Modifier.fillMaxWidth()
        )
        CategoryField(
            state.category, CommitmentCategory.entries, R.string.form_category, R.string.category_uncategorized
        ) { onChange(state.copy(category = it)) }
        OutlinedTextField(
            value = state.notes,
            onValueChange = { onChange(state.copy(notes = it.take(CommitmentFormState.MAX_NOTES))) },
            label = { Text(stringResource(R.string.form_notes)) },
            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
            minLines = 2,
            modifier = Modifier.fillMaxWidth()
        )
    }

    if (showDatePicker) {
        DeadlinePickerDialog(
            deadline = state.deadline,
            onPick = { onChange(state.copy(deadline = it)) },
            onDismiss = { showDatePicker = false }
        )
    }
}

/** Converts between the picker's UTC days and the stored local noon. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DeadlinePickerDialog(deadline: Long?, onPick: (Long) -> Unit, onDismiss: () -> Unit, futureOnly: Boolean = false) {
    val today = DeadlineRules.toPicker(System.currentTimeMillis())
    val picker = rememberDatePickerState(
        initialSelectedDateMillis = deadline?.let { DeadlineRules.toPicker(it) },
        selectableDates = object : SelectableDates {
            override fun isSelectableDate(utcTimeMillis: Long) = !futureOnly || utcTimeMillis > today
        }
    )
    DatePickerDialog(
        onDismissRequest = onDismiss,
        confirmButton = {
            TextButton(
                enabled = picker.selectedDateMillis != null,
                onClick = {
                    picker.selectedDateMillis?.let { onPick(DeadlineRules.fromPicker(it)) }
                    onDismiss()
                }
            ) { Text(stringResource(R.string.ok)) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.cancel)) } }
    ) {
        // Large text makes the calendar taller than a phone.
        DatePicker(state = picker, modifier = Modifier.verticalScroll(rememberScrollState()))
    }
}

@Composable
private fun DeadlineField(deadline: Long?, onPick: () -> Unit, onClear: () -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        OutlinedTextField(
            value = deadline?.let(::formatDay).orEmpty(),
            onValueChange = {},
            readOnly = true,
            label = { Text(stringResource(R.string.form_deadline)) },
            placeholder = { Text(stringResource(R.string.form_deadline_hint)) },
            supportingText = if (deadline != null && DeadlineRules.isPast(deadline)) {
                { Text(stringResource(R.string.form_deadline_past)) }
            } else {
                null
            },
            trailingIcon = {
                IconButton(onClick = onPick) {
                    Icon(Icons.Default.CalendarToday, stringResource(R.string.form_pick_date))
                }
            },
            singleLine = true,
            modifier = Modifier.weight(1f)
        )
        if (deadline != null) TextButton(onClick = onClear) { Text(stringResource(R.string.clear)) }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CategoryField(
    category: CommitmentCategory,
    options: List<CommitmentCategory>,
    @StringRes label: Int,
    /** What to call the choice that is none of the others. */
    @StringRes generalLabel: Int,
    onChange: (CommitmentCategory) -> Unit
) {
    var expanded by rememberSaveable { mutableStateOf(false) }
    @Composable
    fun name(option: CommitmentCategory) =
        stringResource(if (option == CommitmentCategory.UNCATEGORIZED) generalLabel else option.label)
    ExposedDropdownMenuBox(expanded = expanded, onExpandedChange = { expanded = it }) {
        OutlinedTextField(
            value = name(category),
            onValueChange = {},
            readOnly = true,
            label = { Text(stringResource(label)) },
            trailingIcon = { ExposedDropdownMenuDefaults.TrailingIcon(expanded = expanded) },
            modifier = Modifier.fillMaxWidth().menuAnchor(ExposedDropdownMenuAnchorType.PrimaryNotEditable)
        )
        ExposedDropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            options.forEach { option ->
                DropdownMenuItem(
                    text = { Text(name(option)) },
                    onClick = {
                        onChange(option)
                        expanded = false
                    }
                )
            }
        }
    }
}
