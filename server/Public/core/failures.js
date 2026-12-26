const phoneFailures = {
    bad_request: 'The phone did not understand that. Check that the app is up to date.',
    disconnected: 'The phone disconnected before it answered.',
    download_failed: 'The phone could not download that video.',
    empty_playlist: 'This playlist has no videos ready to play. Add some on the phone.',
    no_reply: 'The phone did not answer. Check that Player is open.',
    no_video: 'Nothing is loaded on the phone. Pick a video first.',
    not_in_profile: 'That video is not in this profile’s playlist. Add it in Profiles on the phone.',
    playback_failed: 'The phone could not play that video. The file may be damaged.',
    superseded: 'Something newer was chosen, so that video did not play.',
    sync_failed: 'The sync did not finish. Try again to fetch the rest.',
    unknown_profile: 'That profile is no longer on the phone.',
    unknown_video: 'The phone does not know that video yet. Sync it first.',
};

export const phoneFailure = (reason) => phoneFailures[reason] ?? 'The phone could not do that.';
