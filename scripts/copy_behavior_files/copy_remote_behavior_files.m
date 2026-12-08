function [final_status, msg, missing_files] = copy_remote_behavior_files(location)
% Copy this rig's behavior files that are not ingested yet to cup.
%
% final_status   0 if any copy failed
% msg            every failed copy, collated into one message
% missing_files  finished sessions from the last 60 days with no file on the
%                rig nor on cup, or whose cup path can't be resolved
%                ('subject date #n: local path'). They are not marked
%                invalid: the file may be saved elsewhere, and
%                find_sessions_missing_records alerts about them after 3 days
%                so someone can decide. Older ones are only in that alert, so
%                this job doesn't look for every one ever on cup each night.
%
% Sessions without a file are no longer marked invalid, so only the sessions
% the pipeline still retries are queried (lab.utils.session_retry_window):
% unfinished ones (mostly runs aborted before a file was saved) are left out
% after 60 days, as in acquisition.Session's key source. Otherwise they would
% pile up in this query.
%
% One session's bad path never stops the others being copied: it is a failure
% (file on the rig) or a missing file (no file on the rig).

[retry_window, recent_days] = lab.utils.session_retry_window();

%Get sessions that are not yet in behavior DB (most probable not being copied yet
key = struct();
key.session_location = location;
key.invalid_session = 0;
session_info = fetch(((acquisition.SessionStarted) - behavior.TowersSession) & key & ...
    retry_window, '*');

final_status = 1;
failures = {};
missing_files = {};
oldest_checked = datetime('today') - days(recent_days);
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

    elseif session_info(i).is_finished && ...
            datetime(session_info(i).session_date) >= oldest_checked
        try
            [~, new_remote_file] = lab.utils.get_path_from_official_dir(session_info(i).new_remote_path_behavior_file);
            on_cup = ~isempty(new_remote_file) && isfile(new_remote_file);
            reason = '';
        catch err
            on_cup = false;
            reason = sprintf(' (cup path not resolved: %s)', err.message);
        end
        if ~on_cup
            missing_files{end+1} = sprintf('%s: %s%s', session_text, ...
                session_info(i).local_path_behavior_file, reason); %#ok<AGROW>
        end
    end

end

msg = collate_messages(failures, 10);
