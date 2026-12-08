function [final_status, msg, missing_files] = copy_remote_behavior_files(location)
% Copy this rig's behavior files that are not ingested yet to cup.
%
% final_status   0 if any copy failed
% msg            every failed copy, collated into one message
% missing_files  finished sessions from the last 60 days with no file on the
%                rig nor on cup ('subject date #n: local path'). They are not
%                marked invalid: the file may be saved elsewhere, and
%                find_sessions_missing_records alerts about them after 3 days
%                so someone can decide. Older ones are only in that alert, so
%                this job doesn't look for every one ever on cup each night.
%
% Sessions without a file are no longer marked invalid, so unfinished ones
% (mostly runs aborted before a file was saved) are left out after 60 days,
% as acquisition.Session's key source does. Otherwise they would pile up in
% this query.

RECENT_DAYS = 60;

%Get sessions that are not yet in behavior DB (most probable not being copied yet
key = struct();
key.session_location = location;
key.invalid_session = 0;
session_info = fetch(((acquisition.SessionStarted) - behavior.TowersSession) & key & ...
    sprintf('(is_finished = 1 OR session_date >= CURDATE() - INTERVAL %d DAY)', RECENT_DAYS), '*');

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
        % Get full new remote filepath
        [~, new_remote_file] = lab.utils.get_path_from_official_dir(session_info(i).new_remote_path_behavior_file);
        [status, this_msg] = copy_single_behavior_file_cup(session_info(i).local_path_behavior_file, new_remote_file, ...
            session_info(i).session_date, session_info(i).session_number);
        % Report when something happened while copying files
        if ~status
            final_status = 0;
            failures{end+1} = sprintf('%s: %s', session_text, this_msg); %#ok<AGROW>
        end

    elseif session_info(i).is_finished && ...
            datetime(session_info(i).session_date) >= oldest_checked
        [~, new_remote_file] = lab.utils.get_path_from_official_dir(session_info(i).new_remote_path_behavior_file);
        if isempty(new_remote_file) || ~isfile(new_remote_file)
            missing_files{end+1} = sprintf('%s: %s', session_text, ...
                session_info(i).local_path_behavior_file); %#ok<AGROW>
        end
    end

end

msg = collate_messages(failures, 10);
