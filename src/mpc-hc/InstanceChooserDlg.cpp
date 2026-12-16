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

#include "stdafx.h"
#include "mplayerc.h"
#include "InstanceChooserDlg.h"

// CInstanceChooserDlg dialog

IMPLEMENT_DYNAMIC(CInstanceChooserDlg, CMPCThemeDialog)

CInstanceChooserDlg::CInstanceChooserDlg(const std::vector<InstanceChooserEntry>& entries, CWnd* pParent /*= nullptr*/)
    : CMPCThemeDialog(CInstanceChooserDlg::IDD, pParent)
    , m_entries(entries)
    , m_hSelected(nullptr)
{
}

CInstanceChooserDlg::~CInstanceChooserDlg()
{
}

void CInstanceChooserDlg::DoDataExchange(CDataExchange* pDX)
{
    CMPCThemeDialog::DoDataExchange(pDX);
    fulfillThemeReqs();
}

BEGIN_MESSAGE_MAP(CInstanceChooserDlg, CMPCThemeDialog)
    ON_LBN_DBLCLK(IDC_INSTANCE_CHOOSER_LIST, OnListDblClk)
END_MESSAGE_MAP()

// CInstanceChooserDlg message handlers

BOOL CInstanceChooserDlg::OnInitDialog()
{
    CMPCThemeDialog::OnInitDialog();

    HWND hList = ::GetDlgItem(m_hWnd, IDC_INSTANCE_CHOOSER_LIST);
    if (hList) {
        const CString presetFormat = ResStr(IDS_INSTANCE_CHOOSER_PRESET);
        const CString noPreset = ResStr(IDS_INSTANCE_CHOOSER_NO_PRESET);
        const CString unknownPreset = ResStr(IDS_INSTANCE_CHOOSER_UNKNOWN_PRESET);

        for (const auto& entry : m_entries) {
            CString presetText;
            if (entry.preset > 0) {
                presetText.Format(presetFormat.GetString(), entry.preset);
            } else if (entry.preset == 0) {
                presetText = noPreset;
            } else {
                presetText = unknownPreset;
            }

            CString item;
            item.Format(L"[%s] %s", presetText.GetString(), entry.title.GetString());
            ::SendMessageW(hList, LB_ADDSTRING, 0, reinterpret_cast<LPARAM>(item.GetString()));
        }

        ::SendMessageW(hList, LB_SETCURSEL, 0, 0);
        ::SetFocus(hList);
        return FALSE; // focus was set manually
    }

    return TRUE;
}

void CInstanceChooserDlg::OnOK()
{
    HWND hList = ::GetDlgItem(m_hWnd, IDC_INSTANCE_CHOOSER_LIST);
    const int sel = hList ? static_cast<int>(::SendMessageW(hList, LB_GETCURSEL, 0, 0)) : LB_ERR;
    if (sel >= 0 && sel < static_cast<int>(m_entries.size())) {
        m_hSelected = m_entries[sel].hWnd;
        EndDialog(IDOK);
    } else {
        EndDialog(IDCANCEL);
    }
}

void CInstanceChooserDlg::OnListDblClk()
{
    OnOK();
}
