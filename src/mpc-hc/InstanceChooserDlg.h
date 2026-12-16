/*
 * (C) 2026 see Authors.txt
 *
 * This file is part of MPC-HC.
 *
 * MPC-HC is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 3 of the License, or
 * (at your option) any later version.
 *
 * MPC-HC is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <http://www.gnu.org/licenses/>.
 *
 */

#pragma once

#include <vector>
#include "CMPCThemeDialog.h"

struct InstanceChooserEntry {
    HWND hWnd = nullptr;
    CString title;
    int preset = 0; // 0 = no window preset, -1 = unknown
};

// Shown when a file or playlist is passed to MPC-HC while several instances are
// running and no target preset was requested on the command line. Lists every
// instance with its window preset and title; OK sends to the selected one,
// Cancel closes the process without sending anything.
class CInstanceChooserDlg : public CMPCThemeDialog
{
    DECLARE_DYNAMIC(CInstanceChooserDlg)

public:
    explicit CInstanceChooserDlg(const std::vector<InstanceChooserEntry>& entries, CWnd* pParent = nullptr);
    virtual ~CInstanceChooserDlg();

    HWND GetSelectedWindow() const { return m_hSelected; }

    // Dialog Data
    enum { IDD = IDD_INSTANCE_CHOOSER };

protected:
    virtual void DoDataExchange(CDataExchange* pDX);    // DDX/DDV support
    virtual BOOL OnInitDialog();
    virtual void OnOK();

    afx_msg void OnListDblClk();

    DECLARE_MESSAGE_MAP()

private:
    std::vector<InstanceChooserEntry> m_entries;
    HWND m_hSelected;
};
