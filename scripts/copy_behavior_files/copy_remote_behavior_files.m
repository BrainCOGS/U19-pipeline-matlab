function [final_status, msg, missing_files, aborted_runs] = copy_remote_behavior_files(location)
% Copy this rig's behavior files that are not ingested yet to cup.
%
% final_status   0 if any copy failed
% msg            every failed copy, collated into one message
% missing_files  sessions from the last 60 days with no file on the rig nor
%                on cup, or whose cup path can't be resolved
%                ('subject date #n: local path'), except unfinished ones from
%                today and yesterday that will be flagged as aborted runs
%                (below) if still missing. They are not marked
%                invalid: the file may be saved elsewhere, and
%                find_sessions_missing_records alerts about them after 3 days
%                so someone can decide. Older ones are only in that alert, so
%                this job doesn't look for every one ever on cup each night.
% aborted_runs   sessions flagged invalid_session here ('subject date #n'):
%                runs aborted before ViRMEn saved a file. Only this job can
%                tell them apart, as it sees both the rig and cup. A session
%                is flagged only when all of these hold:
%                  - it is unfinished (is_finished = 0)
%                  - it has no acquisition.Session row (the rig inserts one
%                    when it saves the file at the end of training)
%                  - it ran before yesterday, so it isn't still running
%                  - there is no file on the rig, and none on cup, while the
%                    rig's drive (or share) for the file is there
%                  - the folder on cup that holds every behavior file
%                    (BehaviorRootDataDir) is reachable, and the session's
%                    file belongs under it, so a cup outage (or a file kept
%                    on another share) doesn't look like a missing file
%                Nothing is looked up on cup for an older session that can't
%                be flagged.
%
% Whether a session is finished doesn't decide whether its file is copied: a
% file on the rig is copied at any age. Sessions leave this list once they are
% in behavior.TowersSession or flagged invalid_session, and sessions that
% never get a TowersSession (is_bad_session, or another task) 60 days after
% they ran, so the list doesn't grow for ever.
%
% One session's bad path never stops the others being copied: it is a failure
% (file on the rig) or a missing file (no file on the rig).

RECENT_DAYS = 60;

%Get sessions that are not yet in behavior DB (most probable not being copied yet
key = struct();
key.session_location = location;
key.invalid_session = 0;
never_towers = proj(acquisition.Session & '(is_bad_session = 1 OR task <> "Towers")' & ...
    sprintf('session_date < CURDATE() - INTERVAL %d DAY', RECENT_DAYS));
to_copy = (acquisition.SessionStarted - behavior.TowersSession - never_towers) & key;
session_info = fetch(to_copy, '*');
ingested = fetch(to_copy & proj(acquisition.Session));
ingested_ids = arrayfun(@session_id, ingested, 'UniformOutput', false);
behavior_root = behavior_root_on_cup();

final_status = 1;
failures = {};
missing_files = {};
aborted_runs = {};
oldest_checked = datetime('today') - days(RECENT_DAYS);
latest_aborted = datetime('today') - days(2);
% For each of the sessions copy corresponding files
for i=1:length(session_info)

    session_text = sprintf('%s %s #%d', session_info(i).subject_fullname, ...
        session_info(i).session_date, session_info(i).session_number);
    session_date = datetime(session_info(i).session_date);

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
        continue
    end

    recent = session_date >= oldest_checked;
    unfinished = ~isempty(behavior_root) && ~session_info(i).is_finished && ...
        ~ismember(session_id(session_info(i)), ingested_ids);
    maybe_aborted = unfinished && session_date <= latest_aborted;
    if ~(recent || maybe_aborted)
        continue
    end
    try
        [~, new_remote_file] = lab.utils.get_path_from_official_dir(session_info(i).new_remote_path_behavior_file);
        reason = '';
        if isempty(new_remote_file)
            reason = ' (cup path not resolved)';
        end
    catch err
        new_remote_file = '';
        reason = sprintf(' (cup path not resolved: %s)', err.message);
    end
    % Only a file that belongs under the reachable behavior folder can be
    % known to be missing, and only when the rig's own drive (or share) for
    % it is there: a disconnected D: or share isn't "no file on the rig".
    flaggable = unfinished && isempty(reason) && is_under(new_remote_file, behavior_root) && ...
        local_root_reachable(session_info(i).local_path_behavior_file);
    can_flag = flaggable && session_date <= latest_aborted;
    if ~(recent || can_flag)
        continue
    end
    if ~isempty(new_remote_file) && isfile(new_remote_file)
        continue
    end
    if can_flag
        session_key = struct('subject_fullname', session_info(i).subject_fullname, ...
            'session_date', session_info(i).session_date, ...
            'session_number', session_info(i).session_number);
        try
            update(acquisition.SessionStarted & session_key, 'invalid_session', 1);
            aborted_runs{end+1} = session_text; %#ok<AGROW>
        catch err
            missing_files{end+1} = sprintf('%s: %s (aborted run, not flagged: %s)', session_text, ...
                session_info(i).local_path_behavior_file, err.message); %#ok<AGROW>
        end
    elseif flaggable
        % Most likely a run aborted today or yesterday: flagged on a later
        % night if its file is still missing, and not reported meanwhile.
        continue
    elseif recent
        missing_files{end+1} = sprintf('%s: %s%s', session_text, ...
            session_info(i).local_path_behavior_file, reason); %#ok<AGROW>
    end

end

msg = collate_messages(failures, 10);
end


function id = session_id(row)
    id = sprintf('%s|%s|%d', row.subject_fullname, row.session_date, row.session_number);
end


function root = behavior_root_on_cup()
% The folder on cup that holds every behavior file (BehaviorRootDataDir, where
% create_new_behavior_filename puts them), when it can be reached from here;
% '' otherwise, and then nothing is flagged.
    root = '';
    try
        custom = lab.utils.get_dj_custom_variables();
        [~, local_path] = lab.utils.get_path_from_official_dir(custom.BehaviorRootDataDir);
        if ~isempty(local_path) && isfolder(local_path)
            root = local_path;
        end
    catch
        % Unknown: nothing is flagged.
    end
end


function reachable = local_root_reachable(path)
% Whether the drive (C:\) or share (\\server\share) the rig saved to is there.
% Unknown kinds of path count as unreachable, so nothing is flagged.
    root = regexp(path, '^[A-Za-z]:[\\/]', 'match', 'once');
    if isempty(root)
        root = regexp(path, '^(\\\\|//)[^\\/]+[\\/][^\\/]+', 'match', 'once');
    end
    reachable = ~isempty(root) && isfolder(root);
end


function under = is_under(path, folder)
% Whether path is inside folder, whatever the separators and case.
    normalize = @(p) lower(regexprep(strrep(p, '\', '/'), '/+$', ''));
    under = ~isempty(path) && ~isempty(folder) && ...
        startsWith(normalize(path), [normalize(folder) '/']);
end
