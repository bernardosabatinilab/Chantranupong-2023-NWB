% generateCSV - Convert Source data_manuscript.xlsx to a clean CSV.
% Run from the directory containing the Excel file.

excelPath = 'Source data_manuscript.xlsx';
sheetNames  = {'Fig 1', 'Fig 2', 'Fig 3', 'Fig 4', 'Fig 5', ...
               'ED Fig 3', 'ED Fig 10', 'ED Fig 12', 'ED Fig16'};
folderNames = {'Fig1', 'Fig2', 'Fig3', 'Fig4', 'Fig5', ...
               'EDFig3', 'EDFig10', 'EDFig12', 'EDFig16'};

headers = {'Figure','Mouse','Session','Genotype', ...
           'Ch5_Virus','Ch5_Dilution','Ch6_Virus','Ch6_Dilution', ...
           'Ch1_Virus','Ch1_Dilution','Ch2_Virus','Ch2_Dilution', ...
           'LeftFiber','RightFiber'};

allData = {};

for s = 1:length(sheetNames)
    raw = readcell(excelPath, 'Sheet', sheetNames{s});
    currentMouse = '';

    for r = 2:size(raw, 1)
        % Column A: Mouse ID (forward-fill)
        mouseVal = raw{r, 1};
        try
            valid = ~any(ismissing(mouseVal)) && ~isempty(mouseVal);
        catch
            valid = ~isempty(mouseVal);
        end
        if valid
            if isnumeric(mouseVal)
                currentMouse = num2str(mouseVal);
            else
                currentMouse = strtrim(char(mouseVal));
            end
        end
        if isempty(currentMouse), continue; end

        % Column B: Session date
        sessionVal = raw{r, 2};
        try
            sessionEmpty = any(ismissing(sessionVal)) || isempty(sessionVal);
        catch
            sessionEmpty = isempty(sessionVal);
        end
        if sessionEmpty, continue; end
        if isnumeric(sessionVal)
            sessionStr = sprintf('%08d', sessionVal);
        else
            sessionStr = strtrim(char(sessionVal));
        end

        row = cell(1, 14);
        row{1} = folderNames{s};
        row{2} = currentMouse;
        row{3} = sessionStr;

        % Column C: Genotype
        row{4} = safeReadCell(raw, r, 3);

        % Columns D-K: virus codes and dilutions for Ch5, Ch6, Ch1, Ch2
        for ch = 1:4
            colVirus = 4 + (ch-1)*2;
            colDil   = colVirus + 1;
            row{4 + ch*2 - 1} = safeReadCell(raw, r, colVirus);
            row{4 + ch*2}     = safeReadCell(raw, r, colDil);
        end

        % Columns L-M: Fiber locations
        row{13} = safeReadCell(raw, r, 12);
        row{14} = safeReadCell(raw, r, 13);

        allData = [allData; row]; %#ok<AGROW>
    end
end

T = cell2table(allData, 'VariableNames', headers);
writetable(T, 'manuscript_sessions.csv');
fprintf('Wrote %d rows to manuscript_sessions.csv\n', height(T));


function str = safeReadCell(raw, r, col)
    str = '';
    if size(raw, 2) < col, return; end
    val = raw{r, col};
    try
        if any(ismissing(val)) || isempty(val), return; end
    catch
        if isempty(val), return; end
    end
    if isnumeric(val)
        str = strtrim(num2str(val, '%.10g'));
    else
        str = strtrim(char(string(val)));
    end
end
