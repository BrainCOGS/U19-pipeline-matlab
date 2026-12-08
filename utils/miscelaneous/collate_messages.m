function msg = collate_messages(lines, max_lines)
% COLLATE_MESSAGES Join many failure messages into one alert's text.
%
%   msg = collate_messages(lines, max_lines)
%
%   lines      cell array of one-line failure messages
%   max_lines  how many to list (default 10); the rest are counted
%
%   Returns '' for no lines, otherwise "N failure(s):" and one line each, so a
%   job that fails many times sends one message that names every failure
%   instead of only the last one.
%
% Example:
%   collate_messages({'a.mat: Access is denied', 'b.mat: No space left'})

    if nargin < 2
        max_lines = 10;
    end
    if isempty(lines)
        msg = '';
        return
    end

    n = numel(lines);
    shown = lines(1:min(n, max_lines));
    msg = sprintf('%d failure(s):\n%s', n, strjoin(strcat({'- '}, shown), newline));
    if n > max_lines
        msg = sprintf('%s\n... and %d more', msg, n - max_lines);
    end
end
