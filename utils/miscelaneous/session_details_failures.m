function [keys, errors] = session_details_failures(key, err)
% SESSION_DETAILS_FAILURES Sessions whose follow-up records failed to insert.
%
%   session_details_failures(key, err)            remembers one failure
%   [keys, errors] = session_details_failures()   returns the failures
%                                                 remembered so far, and
%                                                 forgets them
%
%   acquisition.Session inserts a session's follow-up records (water earned,
%   manipulations, subtasks, video) after the session row, and a failure there
%   doesn't stop the session being ingested. The row is in, so populate never
%   tries those records again: populate_tables takes these failures after
%   populating acquisition.Session and sends them with the populate errors,
%   so someone adds the missing records. Kept in memory for this MATLAB
%   session only.

    persistent stored_keys stored_errors
    if isempty(stored_errors)
        stored_keys = struct('subject_fullname', {}, 'session_date', {}, ...
            'session_number', {});
        stored_errors = MException.empty;
    end
    if nargin == 2
        stored_keys(end+1) = struct('subject_fullname', key.subject_fullname, ...
            'session_date', key.session_date, 'session_number', key.session_number);
        stored_errors(end+1) = err;
        return
    end
    keys = stored_keys;
    errors = stored_errors;
    stored_keys = [];
    stored_errors = [];
end
