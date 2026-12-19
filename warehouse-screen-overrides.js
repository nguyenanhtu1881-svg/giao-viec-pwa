(() => {
  "use strict";
  const host = document.getElementById("intakeHistory");
  if (!host) return;

  const setOptionLabel = (select, value, label) => {
    const option = [...select.options].find(item => item.value === value);
    if (option && option.textContent !== label) option.textContent = label;
  };

  function applyWarehouseLabels() {
    host.querySelectorAll("[data-warehouse-stock]").forEach(stock => {
      const card = stock.closest("article");
      if (!card) return;
      const label = stock.closest("label");
      if (label && label.firstChild?.nodeType === Node.TEXT_NODE) {
        label.firstChild.nodeValue = "Tình trạng phụ tùng";
      }
      setOptionLabel(stock, "pending", "Chọn tình trạng");
      setOptionLabel(stock, "full", "Xuất kho đủ");
      setOptionLabel(stock, "partial", "Chưa xuất kho xong");

      const note = card.querySelector('[data-warehouse-note="' + CSS.escape(stock.dataset.warehouseStock) + '"]');
      if (note) {
        const noteLabel = note.closest("label");
        if (noteLabel && noteLabel.firstChild?.nodeType === Node.TEXT_NODE) {
          noteLabel.firstChild.nodeValue = "Các mục chưa xuất kho";
        }
        note.placeholder = "Bắt buộc ghi rõ phụ tùng chưa xuất kho...";
        note.required = stock.value === "partial";
        if (!stock.dataset.warehouseRequiredBound) {
          stock.addEventListener("change", () => {
            note.required = stock.value === "partial";
          });
          stock.dataset.warehouseRequiredBound = "true";
        }
      }

      const quote = card.querySelector('[data-warehouse-quote="' + CSS.escape(stock.dataset.warehouseStock) + '"]');
      if (quote) {
        setOptionLabel(quote, "unknown", "Chọn tình trạng");
        setOptionLabel(quote, "available", "Đủ chứng từ");
        setOptionLabel(quote, "missing", "Chưa có báo giá");
      }
    });

    host.querySelectorAll(".task-meta strong").forEach(node => {
      const labels = {
        "Đã xuất đủ": "Xuất kho đủ",
        "Xuất một phần": "Chưa xuất kho xong",
        "Đã có báo giá": "Đủ chứng từ"
      };
      const next = labels[node.textContent.trim()];
      if (next && node.textContent !== next) node.textContent = next;
    });

    host.querySelectorAll(".task-notes strong").forEach(node => {
      const labels = {
        "Xuất phụ tùng: Đã xuất đủ": "Tình trạng phụ tùng: Xuất kho đủ",
        "Xuất phụ tùng: Xuất một phần": "Tình trạng phụ tùng: Chưa xuất kho xong",
        "Tình trạng báo giá: Đã có báo giá": "Tình trạng báo giá: Đủ chứng từ"
      };
      const next = labels[node.textContent.trim()];
      if (next && node.textContent !== next) node.textContent = next;
    });
  }

  const observer = new MutationObserver(applyWarehouseLabels);
  observer.observe(host, { childList: true, subtree: true });
  applyWarehouseLabels();
})();