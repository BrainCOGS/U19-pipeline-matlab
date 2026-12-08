function [final_status, msg, missing_files] = copy_remote_behavior_files(location)
% Copy this rig's behavior files that are not ingested yet to cup.
%
% final_status   0 if any copy failed
% msg            every failed copy, collated into one message
% missing_files  sessions from the last 60 days with no file on the rig nor
%                on cup, or whose cup path can't be resolved
%                ('subject date #n: local path'). Unfinished ones are marked:
%                usually a run aborted before ViRMEn saved, but the rig sets
%                is_finished only after its own database insert succeeds, so
%                a saved session can be unfinished too. They are not marked
%                invalid: find_sessions_missing_records alerts about finished
%                ones after 3 days so someone can decide. Older ones are only
%                in that alert, so this job doesn't look for every one ever
%                on cup each night.
%
% Whether a session is finished doesn't decide whether its file is copied: a
% file on the rig is copied at any age. Sessions leave this list once they are
% in behavior.TowersSession or flagged invalid_session, and bad sessions
% (is_bad_session, which never get a TowersSession) after 60 days, so the
% list doesn't grow for ever.
%
% One session's bad path never stops the others being copied: it is a failure
% (file on the rig) or a missing file (no file on the rig).

RECENT_DAYS = 60;

%Get sessions that are not yet in behavior DB (most probable not being copied yet
key = struct();
key.session_location = location;
key.invalid_session = 0;
old_bad_sessions = proj(acquisition.Session & 'is_bad_session = 1' & ...
    sprintf('session_date < CURDATE() - INTERVAL %d DAY', RECENT_DAYS));
session_info = fetch((acquisition.SessionStarted - behavior.TowersSession - old_bad_sessions) & key, '*');

final_status = 1;
failures = {};
missing_files = {};
oldest_checked = datetime('today') - days(RECENT_DAYS);
% For each of the sessions copy corresponding files
for i=1:length(session_info)

    session_text = sprintf('%s %s #%d', session_info(i).subject_fullname, ...
        session_info(i).session_date, session_info(i).session_number);

    % Check if local file exists
    if isfile(session_info(i).local_path_behavior_file)
        % Get full new remote filepath, then copy
        try
            [~, new_remote_file] = lab.utils.get_path_from_official_dir(session_info(i).new_remote_path_behavior_file);
            [status, this_msg] = copy_single_behavior_file_cup(session_info(i).local_path_behavior_file, new_remote_file, ...
                session_info(i).session_date, session_info(i).session_number);
        catch err
            status = 0;
            this_msg = err.message;
        end
        % Report when something happened while copying files
        if ~status
            final_status = 0;
            failures{end+1} = sprintf('%s: %s', session_text, this_msg); %#ok<AGROW>
        end

    elseif datetime(session_info(i).session_date) >= oldest_checked
        try
            [~, new_remote_file] = lab.utils.get_path_from_official_dir(session_info(i).new_remote_path_behavior_file);
            on_cup = ~isempty(new_remote_file) && isfile(new_remote_file);
            reason = '';
        catch err
            on_cup = false;
            reason = sprintf(' (cup path not resolved: %s)', err.message);
        end
        if ~on_cup
            if ~session_info(i).is_finished
                reason = [reason ' (unfinished)']; %#ok<AGROW>
            end
            missing_files{end+1} = sprintf('%s: %s%s', session_text, ...
                session_info(i).local_path_behavior_file, reason); %#ok<AGROW>
        end
    end

end

msg = collate_messages(failures, 10);
