function txt = log_value_text(value)
% LOG_VALUE_TEXT  Text of a behavioral file value that should be a name.
%
%   txt = lab.utils.log_value_text(value)
%
%   Behavioral files usually store names (log.version.name, ...) as char and code
%   (log.version.code, log.animal.protocol) as function handles, but some files
%   have a function handle where a char is expected, or a string. Returns a char:
%   the name of a function handle, the char of a string, '' for empty values.

    if isempty(value)
        txt = '';
    elseif isa(value, 'function_handle')
        txt = func2str(value);
    else
        txt = char(value);
    end
end
