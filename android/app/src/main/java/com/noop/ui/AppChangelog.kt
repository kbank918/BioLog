package com.noop.ui

import com.noop.BuildConfig
import com.noop.R
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.HourglassEmpty
import androidx.compose.material.icons.outlined.Science
import androidx.compose.material.icons.outlined.Shield
import androidx.compose.material.icons.outlined.VerifiedUser
import androidx.compose.ui.graphics.vector.ImageVector

// MARK: - AppChangelog
//
// Single source of truth for the in-app "What's New" sheet and the expectation-setting
// copy used in onboarding. BioLog's own releases only: NOOP's, up to 12.0.0, are in the repo CHANGELOG.md.
//
// Icon mapping (SF Symbol → Material, all verified to resolve in material-icons-extended):
//   flask           → Icons.Outlined.Science        (independent / experimental)
//   checkmark.seal  → Icons.Outlined.VerifiedUser   (the supported path)
//   hourglass       → Icons.Outlined.HourglassEmpty (scores build over time)
//   lock.shield     → Icons.Outlined.Shield         (everything stays on-device)

object AppChangelog {

    /**
     * The installed version, without the build's own ending ("-demo", "-debug", "-staging"). The "What's New" sheet
     * shows once whenever the stored last-seen version is a different one, NOOP's "12.0.0" included.
     */
    val CURRENT_VERSION: String = BuildConfig.VERSION_NAME.substringBefore('-')

    data class Release(
        val version: String,
        val title: String,
        val date: String,
        val items: List<String>,
    )

    /** Newest first. The newest is always the version the app ships as (pinned by AppChangelogTest). */
    val releases: List<Release> = listOf(
        Release(
            version = "1.0.1",
            title = uiString(R.string.whats_new_1_0_1_title),
            date = uiString(R.string.whats_new_1_0_0_date),
            items = listOf(
                uiString(R.string.whats_new_1_0_1_design),
                uiString(R.string.whats_new_1_0_1_spo2),
                uiString(R.string.whats_new_1_0_1_alarm),
                uiString(R.string.whats_new_1_0_1_naps),
                uiString(R.string.whats_new_1_0_1_days),
                uiString(R.string.whats_new_1_0_1_backup),
            ),
        ),
        Release(
            version = "1.0.0",
            title = uiString(R.string.l10n_app_changelog_the_first_biolog_release_eeb22cd8),
            date = uiString(R.string.whats_new_1_0_0_date),
            items = listOf(
                uiString(R.string.whats_new_1_0_0_scores),
                uiString(R.string.whats_new_1_0_0_strain),
                uiString(R.string.whats_new_1_0_0_activities),
                uiString(R.string.whats_new_1_0_0_gps),
                uiString(R.string.whats_new_1_0_0_journal),
                uiString(R.string.whats_new_1_0_0_design),
            ),
        ),
    )

    /**
     * Expectation-setting points shown during onboarding and at the top of "What's New". This is the
     * “what is this and what should I expect” story, so people don't have to go read GitHub.
     */
    data class Expectation(
        val icon: ImageVector,
        val title: String,
        val body: String,
    )

    val expectations: List<Expectation> = listOf(
        Expectation(
            icon = Icons.Outlined.Science,
            title = uiString(R.string.l10n_app_changelog_independent_and_experimental_f9b65317),
            body = uiString(R.string.onboarding_expectation_independent_body),
        ),
        Expectation(
            icon = Icons.Outlined.VerifiedUser,
            title = uiString(R.string.l10n_app_changelog_whoop_4_0_is_the_supported_16893d9d),
            body = uiString(R.string.onboarding_expectation_whoop_support_body),
        ),
        Expectation(
            icon = Icons.Outlined.HourglassEmpty,
            title = uiString(R.string.l10n_app_changelog_your_scores_build_over_a_few_41388c54),
            body = uiString(R.string.onboarding_expectation_scores_body),
        ),
        Expectation(
            icon = Icons.Outlined.Shield,
            title = uiString(R.string.l10n_app_changelog_everything_stays_on_your_device_575125e9),
            body = uiString(R.string.onboarding_expectation_local_body),
        ),
    )
}
