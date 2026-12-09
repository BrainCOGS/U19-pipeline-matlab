function [final_status, msg] = copy_remote_behavior_files(location)
% Copy this rig's behavior files that are not ingested yet to cup.
%
% final_status   0 if any copy failed
% msg            every failed copy, collated into one message
%
% One session's bad path never stops the others being copied: it is listed
% as a failure.

%Get sessions that are not yet in behavior DB (most probable not being copied yet
key = struct();
key.session_location = location;
key.invalid_session = 0;
%key.session_date = '2021-09-29'
%session_info = fetch(((acquisition.SessionStarted) ) & key,'*');
%session_keys = fetch(((acquisition.SessionStarted) ) & key);
session_info = fetch(((acquisition.SessionStarted) - behavior.TowersSession) & key,'*');
session_keys = fetch(((acquisition.SessionStarted) - behavior.TowersSession) & key);

final_status = 1;
failures = {};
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

    else
        % if local file does not exist then it is invalid session
        update(acquisition.SessionStarted & session_keys(i), 'invalid_session', 1)
    end
    
end

msg = collate_messages(failures, 10);
