function [restriction, unfinished_days] = session_retry_window()
% SESSION_RETRY_WINDOW The SessionStarted rows the pipeline keeps retrying.
%
%   [restriction, unfinished_days] = lab.utils.session_retry_window()
%
%   Sessions without a behavior file are retried instead of being marked
%   invalid: finished sessions always, unfinished ones (mostly runs aborted
%   before ViRMEn saved a file) for unfinished_days only, or they would pile
%   up. acquisition.Session's key source, the rigs' copy job and
%   find_sessions_missing_records all use this restriction, so the alert
%   lists exactly the sessions the pipeline still retries. The date is
%   computed by the database on each query, so a cached key source never
%   goes stale.

    unfinished_days = 60;
    restriction = sprintf('(is_finished = 1 OR session_date >= CURDATE() - INTERVAL %d DAY)', ...
        unfinished_days);
end
