package com.pearsonmedia.seddly.ui

import android.content.res.Resources
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.local.entity.CommitmentStatus
import com.pearsonmedia.seddly.data.repository.CommitmentRepository
import com.pearsonmedia.seddly.ui.components.formatShortDay
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.receiveAsFlow
import javax.inject.Inject
import javax.inject.Singleton

/** A short confirmation. [undo] returns false when it came too late. */
class UserMessage(val undo: (suspend () -> Boolean)? = null, val text: (Resources) -> String)

/**
 * Confirmations shown above whatever screen is open, so "Undo" is still there
 * after the screen that caused it has closed.
 */
@Singleton
class UserMessages @Inject constructor() {
    private val channel = Channel<UserMessage>(capacity = 8, onBufferOverflow = BufferOverflow.DROP_OLDEST)
    val messages: Flow<UserMessage> = channel.receiveAsFlow()

    fun show(message: UserMessage) {
        channel.trySend(message)
    }
}

/** The changes people can take back, each with its confirmation. */
@Singleton
class UndoableChanges @Inject constructor(
    private val repository: CommitmentRepository,
    private val messages: UserMessages
) {
    /** Marks each one fulfilled or dismissed. */
    suspend fun finish(previous: Collection<CommitmentEntity>, status: CommitmentStatus) {
        val changed = previous.filter { it.status != status.value }
        if (changed.isEmpty()) return
        changed.forEach { repository.updateStatus(it.id, status) }
        val plural = if (status == CommitmentStatus.FULFILLED) R.plurals.marked_fulfilled else R.plurals.marked_dismissed
        messages.show(
            UserMessage(undo = { repository.undoStatus(changed); true }) { it.getQuantityString(plural, changed.size, changed.size) }
        )
    }

    suspend fun snooze(commitment: CommitmentEntity, until: Long) {
        repository.snooze(commitment.id, until)
        messages.show(
            UserMessage(undo = { repository.snooze(commitment.id, commitment.snoozedUntil); true }) {
                it.getString(R.string.snoozed_until, formatShortDay(until))
            }
        )
    }

    suspend fun delete(id: String) {
        repository.delete(id)
        messages.show(UserMessage(undo = { repository.restore(id) }) { it.getString(R.string.commitment_deleted) })
    }
}
