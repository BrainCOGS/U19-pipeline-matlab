function results = add_populate_failure(results, step, failed_keys, errors)
% ADD_POPULATE_FAILURE Add a populate_tables step's failures to results.
%
%   results = add_populate_failure()  returns an empty results list.
%   results = add_populate_failure(results, step, failed_keys, errors)
%
%   step         the table or function, e.g. 'behavior.TowersBlock'
%   failed_keys  the keys that failed (struct array; struct([]) for a step
%                without keys)
%   errors       their errors (MException array, as populate returns them),
%                or the one error a step threw
%
%   Nothing is added when errors is empty. report_populate_errors sends the
%   results to Slack.

    if nargin == 0
        results = struct('step', {}, 'keys', {}, 'errors', {});
        return
    end
    if isempty(errors)
        return
    end
    results(end+1) = struct('step', step, 'keys', {failed_keys}, 'errors', {errors});
end
