function missing = find_sessions_missing_records()
% FIND_SESSIONS_MISSING_RECORDS Sessions that still lack pipeline records
% some days after they ran, e.g. because the behavior file never reached cup.
%
%   missing = find_sessions_missing_records()
%
%   A session that started on a rig and isn't flagged invalid_session is
%   expected to have, at least 3 days after it ran:
%     acquisition.Session       (every task)
%     acquisition.SessionBlock  (Towers sessions, unless is_bad_session = 1)
%     behavior.TowersSession    (Towers sessions, unless is_bad_session = 1)
%     behavior.TowersBlock      (each good block, is_bad_block = 0)
%   The task is SessionStarted's. Each session is listed once, for the first
%   record it lacks. report_sessions_missing_records sends the list to
%   Slack, and someone fixes the copy or ingestion, or sets invalid_session /
%   is_bad_session by hand when the session really is bad, which takes it
%   out of the list.
%
%   There is no age limit: the pipeline retries these sessions
%   for ever, so they stay in the alert until they are ingested or flagged,
%   rather than being retried with nobody told.
%
%   Runs aborted before ViRMEn saved a file are flagged invalid_session by
%   the rig's copy job, the only place that can see there is no file on the
%   rig nor on cup. One still here after 3 days (the copy job isn't
%   running, or couldn't reach cup) is listed, under 'behavior file not on
%   cup', so someone flags it.
%
%   testuser* subjects are left out. At most 120 s are spent looking for
%   behavior files on cup, newest sessions first; the rest are reported as
%   unknown, so a slow or unreachable cup can't hold up populate_tables.
%
%   Returns a struct array with subject_fullname, session_date,
%   session_number, session_location, is_finished, missing_table and
%   file_on_cup (true, false or NaN when unknown).

    MIN_AGE_DAYS = 3;
    FILE_CHECK_SECONDS = 120;

    window = sprintf('session_date <= "%s"', ...
        char(datetime('today') - days(MIN_AGE_DAYS), 'yyyy-MM-dd'));
    window = [window ' AND subject_fullname NOT LIKE "testuser%"'];

    % Every check is restricted to these, so flagging a session
    % invalid_session (or is_bad_session below) takes it out of the alert.
    started = acquisition.SessionStarted & window & 'invalid_session = 0';
    % Towers sessions by the task they were started as, so a session of
    % another task isn't expected to have Towers records.
    towers = acquisition.Session & proj(started & struct('task', 'Towers')) & ...
        'is_bad_session = 0';
    % Good blocks of sessions with a TowersSession, compared block by block so
    % a session with only some blocks in TowersBlock is listed too.
    good_blocks = acquisition.SessionBlock & 'is_bad_block = 0' & proj(towers) & ...
        proj(behavior.TowersSession);
    % The right-hand side of each - is proj()'d because the tables share
    % non-key attributes (session_location). Only the left operand of - must
    % not be proj()'d (DataJoint then writes invalid SQL); proj() of a
    % restricted relation used to restrict another, as here and in the fetch
    % below, is fine. All of it runs against the production database.
    checks = {
        'acquisition.Session',      started - proj(acquisition.Session)
        'acquisition.SessionBlock', towers - proj(acquisition.SessionBlock)
        'behavior.TowersSession',   towers - proj(behavior.TowersSession)
        'behavior.TowersBlock',     good_blocks - proj(behavior.TowersBlock)
    };

    missing = [];
    for c = 1:size(checks, 1)
        % Restricted by the relation, not by a list of keys, which DataJoint
        % warns about when it is long.
        info = fetch(acquisition.SessionStarted & proj(checks{c, 2}), 'session_location', ...
            'is_finished', 'new_remote_path_behavior_file');
        if ~isempty(info)
            [info.missing_table] = deal(checks{c, 1});
            missing = [missing; info(:)]; %#ok<AGROW>
        end
    end
    if isempty(missing)
        missing = struct('subject_fullname', {}, 'session_date', {}, 'session_number', {}, ...
            'session_location', {}, 'is_finished', {}, 'missing_table', {}, 'file_on_cup', {});
        return
    end
    % Each session once, for the first record it lacks.
    [~, first] = unique(arrayfun(@session_key_id, missing, 'UniformOutput', false), 'stable');
    missing = reshape(missing(first), 1, []);
    [missing.file_on_cup] = deal(NaN);

    % Newest sessions first, so when the time runs out the ones left unknown
    % are the oldest, which earlier alerts already listed.
    [~, newest_first] = sort({missing.session_date});
    file_check_spent = 0;
    for i = fliplr(newest_first(:)')
        if file_check_spent >= FILE_CHECK_SECONDS
            break
        end
        started_check = tic;
        [path, problem] = resolve_cup_path(missing(i).new_remote_path_behavior_file);
        if isempty(problem)
            missing(i).file_on_cup = isfile(path);
        end
        file_check_spent = file_check_spent + toc(started_check);
    end
    missing = rmfield(missing, 'new_remote_path_behavior_file');
end
