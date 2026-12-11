function txt = log_value_text(value)
% LOG_VALUE_TEXT  Text of a behavioral file value that should be a name.
%
%   txt = lab.utils.log_value_text(value)
%
%   Behavioral files usually store names (log.version.name, ...) as char and code
%   (log.version.code, log.animal.protocol) as function handles, but some files
%   have a function handle where a char is expected, or a string. Returns a
%   single-row char, so it can be concatenated with other text:
%     - '' for empty values
%     - the name of a function handle
%     - a char vector (row or column) or a string as is
%     - a cell of names, a string array or a multi-row char joined with ','
%     - a number or logical as text ('3', '[1 2]', 'true')
%   Any other type is an error (lab:utils:log_value_text:UnsupportedType).

    if isempty(value)
        txt = '';
    elseif isa(value, 'function_handle')
        txt = func2str(value);
    elseif ischar(value) && isvector(value)
        txt = value(:).';
    elseif ischar(value) && ismatrix(value)
        txt = strjoin(cellstr(value), ',');
    elseif isstring(value) || iscell(value)
        parts = cell(1, numel(value));
        for i = 1:numel(value)
            if iscell(value)
                parts{i} = lab.utils.log_value_text(value{i});
            else
                parts{i} = char(value(i));
            end
        end
        txt = strjoin(parts, ',');
    elseif isnumeric(value) || islogical(value)
        txt = mat2str(value);
    else
        error('lab:utils:log_value_text:UnsupportedType', ...
            'Cannot turn a %s into text', class(value));
    end
end
